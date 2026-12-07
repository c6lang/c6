/**
 * linux-host.mjs -- node host for c6c `--target=wasm32` program modules.
 *
 * The contract is the c6os wasm-linux "owner program module" ABI
 * (docs/design/c6-wasm-direct-backend.md ss1 and ss3.2/ss3.6):
 *
 *   import  linux.syscall (i64 nr, i64 a0 .. i64 a6) -> i64   (x86-64 numbers)
 *   export  _start: () -> i64      guest exit code
 *   export  memory                 owner linear memory (i32 offsets)
 *   export  __indirect_function_table (optional here)
 *
 * The host is deliberately synchronous: execution runs on the calling thread
 * until the guest exits, and exit(60)/exit_group(231) are turned into a thrown
 * sentinel (`GuestExit`) exactly like the c6os host does. There is no event
 * loop, no worker, no Asyncify.
 *
 * Pointer arguments are 32-bit offsets into the guest linear memory, passed as
 * i64 and truncated to the low 32 bits (`asU32`). Every memory access goes
 * through the checked helpers below, so a bad pointer turns into `-EFAULT`
 * instead of touching host memory.
 *
 * errno: syscalls return Linux-style `-errno`; unknown numbers return
 * `-ENOSYS` (-38). "非负成功 / -errno" is the return convention of every
 * entry in the SYSCALLS table below; each one carries a comment with its
 * number, its Linux signature and its return convention.
 *
 * Syscalls with real semantics here: 0 read, 1 write, 3 close, 12 brk,
 * 35 nanosleep, 60 exit, 228 clock_gettime, 231 exit_group, plus a small
 * host-fs-backed file layer (4/5/6/217/257/262/8/79/83 and the *at family
 * 258/263/264/267/268/269 + legacy forms 82/84/87/89/90/91/74/75/77/80/332/19/20),
 * in-memory pipes plus a real readiness model for poll(7) (22/32/33/72/16/7),
 * getrandom(318), and the identity/sysinfo stubs (24/63/98/102/107/201).
 * On top of that file layer sits a **synthetic procfs**: guest paths under
 * `/proc` resolve into the generated tree described in the "procfs" section
 * below (`/proc/self/{status,stat,maps,cmdline,environ,exe,fd}` plus
 * `/proc/{version,cpuinfo,meminfo}`), and they never touch the host fs.
 * Numbers that are deliberately left at -ENOSYS (no socket/thread/process/
 * signal machinery in a single-threaded host) are listed with reasons in
 * UNIMPLEMENTED_SYSCALLS.
 */

import crypto from 'node:crypto';
import fs from 'node:fs';
import nodePath from 'node:path';

/* ------------------------------------------------------------------ errors */

/** Thrown by exit(60)/exit_group(231) (and kill on self). Never printed. */
export class GuestExit extends Error {
    constructor(code, reason) {
        const masked = Number(BigInt.asUintN(8, toBig(code)));
        super(reason || `guest exited with code ${masked}`);
        this.name = 'GuestExit';
        this.code = masked;
    }
}

/**
 * The module does not satisfy the wasm-linux ABI (bad binary, missing
 * `memory`/`_start`, unlinkable import, ...). run-c6wasm.mjs maps this to exit
 * code 2, as opposed to a guest trap (exit code 3).
 */
export class WasmStructureError extends Error {
    constructor(reason) {
        super(reason);
        this.name = 'WasmStructureError';
    }
}

/** A guest pointer was out of bounds; syscalls surface it as -EFAULT. */
export class GuestFault extends Error {
    constructor(reason) {
        super(reason);
        this.name = 'GuestFault';
        this.errno = 14;
    }
}

/* ------------------------------------------------------------------- errno */

const E = {
    PERM: 1, NOENT: 2, SRCH: 3, INTR: 4, IO: 5, NXIO: 6, TOOBIG: 7, BADF: 9, AGAIN: 11,
    NOMEM: 12, ACCES: 13, FAULT: 14, BUSY: 16, EXIST: 17, XDEV: 18, NOTDIR: 20,
    ISDIR: 21, INVAL: 22, NFILE: 23, MFILE: 24, NOTTY: 25, SPIPE: 29,
    PIPE: 32, RANGE: 34, NAMETOOLONG: 36, NOSYS: 38, NOTEMPTY: 39, LOOP: 40,
};

/* --------------------------------------------------------- value utilities */

function toBig(value) {
    if (typeof value === 'bigint') return value;
    if (typeof value === 'number') return BigInt(Number.isFinite(value) ? Math.trunc(value) : 0);
    if (typeof value === 'boolean') return value ? 1n : 0n;
    if (value === undefined || value === null) return 0n;
    throw new GuestFault(`cannot convert ${typeof value} to an i64`);
}

const asU32 = (v) => Number(BigInt.asUintN(32, toBig(v)));
const asI32 = (v) => Number(BigInt.asIntN(32, toBig(v)));
const asI64 = (v) => BigInt.asIntN(64, toBig(v));
const alignUp = (v, a) => Math.ceil(v / a) * a;

/* ------------------------------------------------------ linear memory utils */

function viewOf(mem) {
    if (mem instanceof Uint8Array) return mem;
    if (mem instanceof WebAssembly.Memory) return new Uint8Array(mem.buffer);
    if (mem instanceof ArrayBuffer) return new Uint8Array(mem);
    if (mem && mem.buffer instanceof ArrayBuffer) {
        return new Uint8Array(mem.buffer, mem.byteOffset, mem.byteLength);
    }
    throw new GuestFault('no usable linear memory view');
}

function checkRange(view, off, len) {
    if (!Number.isInteger(off) || off < 0) throw new GuestFault(`offset ${off} is not a valid linear-memory address`);
    if (!Number.isInteger(len) || len < 0) throw new GuestFault(`length ${len} is not valid`);
    if (off + len > view.byteLength) {
        throw new GuestFault(`access [${off},${off + len}) out of bounds (memory is ${view.byteLength} bytes)`);
    }
}

/** Copy `len` bytes out of guest memory. Out of bounds throws GuestFault. */
export function readBytes(mem, off, len) {
    const view = viewOf(mem);
    checkRange(view, off, len);
    return view.slice(off, off + len);
}

/** Write `bytes` into guest memory. Out of bounds throws GuestFault. */
export function writeBytes(mem, off, bytes) {
    const view = viewOf(mem);
    const len = bytes.length;
    checkRange(view, off, len);
    view.set(bytes, off);
    return len;
}

/** Read a NUL-terminated UTF-8 string. Out of bounds / missing NUL throws. */
export function readCString(mem, off, maxLen = 1 << 20) {
    const view = viewOf(mem);
    checkRange(view, off, 1);
    const limit = Math.min(view.byteLength, off + maxLen);
    let end = off;
    while (end < limit && view[end] !== 0) end++;
    if (end >= limit) {
        if (limit >= view.byteLength) throw new GuestFault(`unterminated string at 0x${off.toString(16)}`);
        throw new GuestFault(`string at 0x${off.toString(16)} exceeds ${maxLen} bytes`);
    }
    return Buffer.from(view.subarray(off, end)).toString('utf8');
}

/** Write a JS string plus NUL terminator; returns the byte length written. */
export function writeCString(mem, off, str) {
    const body = Buffer.from(String(str), 'utf8');
    const buf = Buffer.alloc(body.length + 1);
    body.copy(buf, 0);
    return writeBytes(mem, off, buf);
}

export function readU8(mem, off) {
    const view = viewOf(mem);
    checkRange(view, off, 1);
    return view[off];
}

export function readU16(mem, off) {
    const view = viewOf(mem);
    checkRange(view, off, 2);
    return view[off] | (view[off + 1] << 8);
}

export function readI32(mem, off) {
    const view = viewOf(mem);
    checkRange(view, off, 4);
    return view[off] | (view[off + 1] << 8) | (view[off + 2] << 16) | (view[off + 3] << 24);
}

export function readU32(mem, off) {
    return readI32(mem, off) >>> 0;
}

export function readU64(mem, off) {
    const view = viewOf(mem);
    checkRange(view, off, 8);
    let v = 0n;
    for (let i = 7; i >= 0; i--) v = (v << 8n) | BigInt(view[off + i]);
    return v;
}

export function readI64(mem, off) {
    return BigInt.asIntN(64, readU64(mem, off));
}

export function writeU8(mem, off, value) {
    const view = viewOf(mem);
    checkRange(view, off, 1);
    view[off] = Number(BigInt.asUintN(8, toBig(value)));
}

export function writeU16(mem, off, value) {
    const view = viewOf(mem);
    checkRange(view, off, 2);
    view[off] = Number(BigInt.asUintN(8, toBig(value)));
    view[off + 1] = Number(BigInt.asUintN(8, toBig(value) >> 8n));
}

export function writeU32(mem, off, value) {
    const view = viewOf(mem);
    checkRange(view, off, 4);
    let v = BigInt.asUintN(32, toBig(value));
    for (let i = 0; i < 4; i++) {
        view[off + i] = Number(v & 0xffn);
        v >>= 8n;
    }
}

export function writeU64(mem, off, value) {
    const view = viewOf(mem);
    checkRange(view, off, 8);
    let v = BigInt.asUintN(64, toBig(value));
    for (let i = 0; i < 8; i++) {
        view[off + i] = Number(v & 0xffn);
        v >>= 8n;
    }
}

export function writeI32(mem, off, value) {
    writeU32(mem, off, value);
}

export function writeI64(mem, off, value) {
    writeU64(mem, off, value);
}

/* ------------------------------------------------- minimal wasm binary read */

/**
 * Read just enough of a wasm binary to know import kinds *and signatures*
 * (WebAssembly.Module.imports() does not expose types). This is what lets the
 * host adapt to a module whose `linux.syscall` import is declared with i32
 * (clang wasm32 is ILP32) instead of the c6 ABI's i64.
 */
function parseWasmModule(bytes) {
    const view = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
    if (view.length < 8) throw new Error('not a wasm module (shorter than the 8-byte header)');
    if (view[0] !== 0x00 || view[1] !== 0x61 || view[2] !== 0x73 || view[3] !== 0x6d) {
        throw new Error('not a wasm module (bad magic)');
    }
    const version = view[4] | (view[5] << 8) | (view[6] << 16) | (view[7] << 24);
    if (version !== 1) throw new Error(`unsupported wasm binary version ${version}`);

    let pos = 8;
    const types = [];
    const imports = [];
    const exports = [];
    const importFuncTypeIdx = [];
    const definedFuncTypeIdx = [];

    const VAL = new Map([
        [0x7f, 'i32'], [0x7e, 'i64'], [0x7d, 'f32'], [0x7c, 'f64'],
        [0x7b, 'v128'], [0x70, 'funcref'], [0x6f, 'externref'],
    ]);
    const valType = (b) => VAL.get(b) || `0x${b.toString(16)}`;

    const need = (n) => {
        if (pos + n > view.length) throw new Error('unexpected end of wasm binary');
    };
    const u8 = () => {
        need(1);
        return view[pos++];
    };
    const leb = () => {
        let result = 0;
        let shift = 0;
        for (;;) {
            const byte = u8();
            result += (byte & 0x7f) * 2 ** shift;
            shift += 7;
            if (!(byte & 0x80)) break;
            if (shift > 63) throw new Error('malformed LEB128 integer');
        }
        return result;
    };
    const str = () => {
        const n = leb();
        need(n);
        const out = Buffer.from(view.subarray(pos, pos + n)).toString('utf8');
        pos += n;
        return out;
    };
    const limits = () => {
        const flag = u8();
        const min = leb();
        const max = flag & 0x01 ? leb() : null;
        return { min, max, shared: !!(flag & 0x02), memory64: !!(flag & 0x04) };
    };

    while (pos < view.length) {
        const id = u8();
        const size = leb();
        need(size);
        const end = pos + size;
        if (id === 1) {
            const count = leb();
            for (let i = 0; i < count; i++) {
                const form = u8();
                if (form !== 0x60) throw new Error(`unsupported wasm type form 0x${form.toString(16)}`);
                const params = [];
                const np = leb();
                for (let j = 0; j < np; j++) params.push(valType(u8()));
                const results = [];
                const nr = leb();
                for (let j = 0; j < nr; j++) results.push(valType(u8()));
                types.push({ params, results });
            }
        } else if (id === 2) {
            const count = leb();
            for (let i = 0; i < count; i++) {
                const module = str();
                const name = str();
                const kind = u8();
                if (kind === 0x00) {
                    const typeIndex = leb();
                    importFuncTypeIdx.push(typeIndex);
                    imports.push({ module, name, kind: 'function', typeIndex, type: types[typeIndex] || null });
                } else if (kind === 0x01) {
                    imports.push({ module, name, kind: 'table', elementType: valType(u8()), limits: limits() });
                } else if (kind === 0x02) {
                    imports.push({ module, name, kind: 'memory', limits: limits() });
                } else if (kind === 0x03) {
                    const valueType = valType(u8());
                    const mutable = u8() !== 0;
                    imports.push({ module, name, kind: 'global', valueType, mutable });
                } else {
                    throw new Error(`bad wasm import kind 0x${kind.toString(16)}`);
                }
            }
        } else if (id === 3) {
            const count = leb();
            for (let i = 0; i < count; i++) definedFuncTypeIdx.push(leb());
        } else if (id === 7) {
            const count = leb();
            for (let i = 0; i < count; i++) {
                const name = str();
                const kind = u8();
                const index = leb();
                const kindName = ['function', 'table', 'memory', 'global'][kind] || `kind${kind}`;
                exports.push({ name, kind: kindName, index });
            }
        }
        pos = end;
    }

    const funcTypes = importFuncTypeIdx.concat(definedFuncTypeIdx);
    for (const entry of exports) {
        if (entry.kind === 'function' && funcTypes[entry.index] !== undefined) {
            entry.type = types[funcTypes[entry.index]] || null;
        }
    }
    return { version, types, imports, exports, funcTypes };
}

function readModuleBytes(source) {
    if (typeof source === 'string') return fs.readFileSync(source);
    if (source instanceof Uint8Array) return source;
    if (source instanceof ArrayBuffer) return new Uint8Array(source);
    throw new TypeError('module source must be a path, a Buffer or a Uint8Array');
}

/* ----------------------------------------------------------- module inspect */

/**
 * Structural report for gates: `{ imports, exports, valid }` where imports are
 * "module.name" strings in binary order and exports are plain names.
 * Extra detail (signatures, section-derived limits, compile error) is included
 * for diagnostics but the three documented fields are always present.
 */
export function inspect(modulePath) {
    const report = {
        imports: [],
        exports: [],
        valid: false,
        size: 0,
        error: null,
        importDetails: [],
        exportDetails: [],
        types: [],
        syscall: null,
    };
    let bytes;
    try {
        bytes = readModuleBytes(modulePath);
    } catch (error) {
        report.error = `cannot read module: ${(error && error.message) || error}`;
        return report;
    }
    report.size = bytes.length;
    try {
        report.valid = WebAssembly.validate(bytes);
        const module = new WebAssembly.Module(bytes);
        const parsed = parseWasmModule(bytes);
        report.imports = WebAssembly.Module.imports(module).map((i) => `${i.module}.${i.name}`);
        report.exports = WebAssembly.Module.exports(module).map((e) => e.name);
        report.importDetails = parsed.imports;
        report.exportDetails = parsed.exports;
        report.types = parsed.types;
        const sc = parsed.imports.find((i) => i.module === 'linux' && i.name === 'syscall');
        report.syscall = sc ? sc.type : null;
    } catch (error) {
        report.valid = false;
        report.error = String((error && error.message) || error);
        report.imports = [];
        report.exports = [];
    }
    return report;
}

/* ------------------------------------------------------------- host state */

const PAGE = 65536;
const DEFAULT_HEAP_BASE = 0x010000;
const MAX_SLEEP_MS = 1000;
const AT_FDCWD = -100;

const O_ACCMODE = 0x3;
const O_RDONLY = 0x0;
const O_WRONLY = 0x1;
const O_RDWR = 0x2;
const O_CREAT = 0x40;
const O_EXCL = 0x80;
const O_TRUNC = 0x200;
const O_APPEND = 0x400;
const O_DIRECTORY = 0x10000;

/* *at(2) 系的 flag 位（x86-64 <fcntl.h>）：0x200 在 unlinkat 里是
 * AT_REMOVEDIR、在 faccessat 里是 AT_EACCESS，名字按各自 syscall 用。 */
const AT_SYMLINK_NOFOLLOW = 0x100;
const AT_REMOVEDIR = 0x200;
const AT_EMPTY_PATH = 0x1000;

const POLLIN = 0x1;
const POLLOUT = 0x4;
const POLLERR = 0x8;
const POLLHUP = 0x10;
const POLLNVAL = 0x20;

const sleepCell = new Int32Array(new SharedArrayBuffer(4));

function sleepSync(ms) {
    const capped = Math.min(Math.max(0, ms), MAX_SLEEP_MS);
    if (capped <= 0) return;
    Atomics.wait(sleepCell, 0, 0, capped);
}

function normalizeBuffer(source) {
    if (source === undefined || source === null) return Buffer.alloc(0);
    if (Buffer.isBuffer(source)) return source;
    if (source instanceof Uint8Array) return Buffer.from(source);
    if (typeof source === 'string') return Buffer.from(source, 'utf8');
    throw new TypeError('stdin must be a Buffer, a Uint8Array or a string');
}

function createState(options) {
    const cwd = options.cwd ? nodePath.resolve(options.cwd) : process.cwd();
    const root = options.root ? nodePath.resolve(options.root) : cwd;
    const state = {
        options,
        memory: null,
        mem: null,
        instance: null,
        exports: null,
        syscallSignature: null,
        syscalls: 0,
        stdout: [],
        stderr: [],
        stdin: normalizeBuffer(options.stdin),
        stdinPos: 0,
        fds: new Map(),
        heapBase: DEFAULT_HEAP_BASE,
        heapEnd: DEFAULT_HEAP_BASE,
        heapBaseOption: options.heapBase === undefined || options.heapBase === null
            ? null : Number(options.heapBase),
        /* guest 看到的 cwd：默认就是宿主 cwd（绝对路径），getcwd(79) 因此和
         * native 报出同一个字符串；chdir(80) 之后跟着变。它只影响
         * getcwd/chdir 的**字符串**，相对路径的解析基点是 cwdHost。 */
        guestCwd: options.guestCwd || cwd,
        root,
        /* 相对路径的解析基点。chdir(80) 进合成 /proc 之后它是 null（虚拟 cwd：
         * 相对路径只可能在 /proc 里），见 procfsBase / resolveGuestPath。 */
        cwdHost: cwd,
        /* 被加载的 .c6wasm 模块：合成 /proc/self/exe 指向它。runWasm 填。 */
        modulePath: null,
        moduleSize: 0,
        argv: options.argv ? options.argv.map(String) : [],
        env: options.env || {},
        stdio: options.stdio || null,
        unimplementedImports: [],
        unimplementedSyscalls: new Set(),
    };
    state.fds.set(0, { fd: 0, kind: 'stdin', flags: 0, readable: true, writable: false });
    state.fds.set(1, { fd: 1, kind: 'stdout', flags: 1, readable: false, writable: true });
    state.fds.set(2, { fd: 2, kind: 'stderr', flags: 1, readable: false, writable: true });
    return state;
}

/** Current linear-memory bytes view; survives memory.grow (buffer detach). */
function memOf(state) {
    const memory = state.memory;
    if (!memory) throw new GuestFault('guest linear memory is not available yet');
    const buffer = memory.buffer;
    if (!state.mem || state.mem.buffer !== buffer || state.mem.byteLength !== buffer.byteLength) {
        state.mem = new Uint8Array(buffer);
    }
    return state.mem;
}

/** Grow linear memory so that [0, need) is addressable. false on failure. */
function ensureMemory(state, need) {
    const memory = state.memory;
    if (!memory) return false;
    if (need <= memory.buffer.byteLength) return true;
    const pages = Math.ceil((need - memory.buffer.byteLength) / PAGE);
    let previous;
    try {
        previous = memory.grow(pages);
    } catch {
        return false;
    }
    if (previous < 0) return false;
    memOf(state);
    return true;
}

function emit(state, which, chunk) {
    const sink = which === 1 ? state.stdio && state.stdio.out : state.stdio && state.stdio.err;
    if (!sink) return;
    if (typeof sink === 'function') sink(chunk);
    else if (typeof sink.write === 'function') sink.write(chunk);
}

function allocFd(state) {
    let fd = 3;
    while (state.fds.has(fd)) fd++;
    return fd;
}

/* ------------------------------------------------------------ path mapping */

/** Is `absolute` inside the confinement root (`state.root`)? */
function insideRoot(state, absolute) {
    const rel = nodePath.relative(state.root, absolute);
    return !rel.startsWith('..') && !nodePath.isAbsolute(rel);
}

/**
 * Map a guest path onto the host filesystem.
 *
 * 相对路径按 (dirfd | cwdHost) 解析；绝对路径先按**宿主绝对路径**解释——
 * 这样 getcwd(79) 报出来的东西和 native 逐字节一致（测试里再拿它 chdir(80)
 * 回来也走得通）——只有落在 root 外面的绝对路径才退回"root 下同名路径"，
 * 免得破掉 root 沙箱。最后统一再做一次 root 检查（`..` 逃逸在两种解释下
 * 都会被拒成 -EACCES）。
 */
function resolveGuestPath(state, dirfd, guestPath) {
    let host;
    if (guestPath.startsWith('/')) {
        const absolute = nodePath.resolve('/', guestPath);
        host = insideRoot(state, absolute)
            ? absolute
            : nodePath.resolve(state.root, guestPath.replace(/^\/+/, ''));
    } else {
        let baseHost;
        if (dirfd === AT_FDCWD || dirfd === undefined) {
            baseHost = state.cwdHost;
        } else {
            const entry = state.fds.get(dirfd);
            if (!entry) return { err: -E.BADF };
            /* 合成 /proc 的 fd 不能当真实路径的基点：让虚拟树上的相对路径落到
             * 宿主 fs 上就是假成功。（正常情况下 procfsResolve 已经先接手了，
             * 这里只是兜底。） */
            if (entry.procfs) return { err: -E.NOENT };
            if (entry.kind === 'dir') baseHost = entry.hostPath;
            else if (entry.kind === 'file') baseHost = nodePath.dirname(entry.hostPath);
            else return { err: -E.BADF };
        }
        /* cwdHost === null：cwd 在合成 /proc 里（chdir 进去过），相对路径不
         * 可能属于真实 fs。 */
        if (baseHost === null || baseHost === undefined) return { err: -E.NOENT };
        host = nodePath.resolve(baseHost, guestPath.length ? guestPath : '.');
    }
    if (!insideRoot(state, host)) return { err: -E.ACCES };
    return { host };
}

function hostErrno(error) {
    switch (error && error.code) {
        case 'ENOENT': return -E.NOENT;
        case 'EEXIST': return -E.EXIST;
        case 'EACCES': return -E.ACCES;
        case 'EPERM': return -E.PERM;
        case 'ENOTDIR': return -E.NOTDIR;
        case 'EISDIR': return -E.ISDIR;
        case 'ENOTEMPTY': return -E.NOTEMPTY;
        case 'EINVAL': return -E.INVAL;
        case 'ENAMETOOLONG': return -E.NAMETOOLONG;
        case 'ELOOP': return -E.LOOP;
        case 'EMFILE': return -E.MFILE;
        default: return -E.IO;
    }
}

/* ------------------------------------------------------------ struct stat */

function writeStat(state, ptr, info) {
    const mem = memOf(state);
    const buf = Buffer.alloc(144);
    const now = BigInt(Math.floor(Date.now() / 1000));
    buf.writeBigUInt64LE(BigInt(info.ino || 1), 8);
    buf.writeBigUInt64LE(BigInt(info.nlink || 1), 16);
    buf.writeUInt32LE(info.mode >>> 0, 24);
    buf.writeUInt32LE((info.uid || 0) >>> 0, 28);
    buf.writeUInt32LE((info.gid || 0) >>> 0, 32);
    buf.writeBigUInt64LE(BigInt(info.rdev || 0), 40);
    buf.writeBigInt64LE(BigInt(info.size || 0), 48);
    buf.writeBigInt64LE(BigInt(info.blksize || 4096), 56);
    buf.writeBigInt64LE(BigInt(Math.ceil((info.size || 0) / 512)), 64);
    buf.writeBigUInt64LE(now, 72);
    buf.writeBigUInt64LE(now, 88);
    buf.writeBigUInt64LE(now, 104);
    writeBytes(mem, ptr, buf);
}

function hostStatInfo(st) {
    let base = 0o100000;
    if (st.isFile()) base = 0o100000;
    else if (st.isDirectory()) base = 0o040000;
    else if (st.isSymbolicLink()) base = 0o120000;
    else if (st.isCharacterDevice()) base = 0o020000;
    else if (st.isBlockDevice()) base = 0o060000;
    else if (typeof st.isFIFO === 'function' && st.isFIFO()) base = 0o010000;
    else if (typeof st.isSocket === 'function' && st.isSocket()) base = 0o140000;
    return {
        mode: base | (st.mode & 0o7777),
        size: Number(st.size) || 0,
        ino: Number(st.ino) || 1,
        nlink: Number(st.nlink) || 1,
        uid: Number(st.uid) || 0,
        gid: Number(st.gid) || 0,
        rdev: 0,
        blksize: 4096,
    };
}

/* ------------------------------------------------------- struct statx (332)
 *
 * struct statx 是 256 字节（include/uapi/linux/stat.h）。宿主只填
 * STATX_BASIC_STATS（0x7ff）那一套：blksize / nlink / uid / gid / mode /
 * ino / size / blocks / 三个时间；btime（出生时间）、mnt_id 和 DIO 对齐这些
 * 宿主根本不知道的字段保持 0 —— 编造数字比留 0 更糟。
 */
function writeStatx(state, ptr, info) {
    const mem = memOf(state);
    const buf = Buffer.alloc(256);
    const nowSec = BigInt(Math.floor(Date.now() / 1000));
    buf.writeUInt32LE(0x7ff, 0);                                          /* stx_mask */
    buf.writeUInt32LE(info.blksize || 4096, 4);                           /* stx_blksize */
    buf.writeBigUInt64LE(0n, 8);                                          /* stx_attributes */
    buf.writeUInt32LE(info.nlink >>> 0, 16);                              /* stx_nlink */
    buf.writeUInt32LE(info.uid >>> 0, 20);                                /* stx_uid */
    buf.writeUInt32LE(info.gid >>> 0, 24);                                /* stx_gid */
    buf.writeUInt16LE(info.mode & 0xffff, 28);                            /* stx_mode */
    buf.writeBigUInt64LE(BigInt(info.ino || 1), 32);                      /* stx_ino */
    buf.writeBigUInt64LE(BigInt(info.size || 0), 40);                     /* stx_size */
    buf.writeBigUInt64LE(BigInt(Math.ceil((info.size || 0) / 512)), 48);  /* stx_blocks */
    buf.writeBigUInt64LE(0n, 56);                                         /* attrs_mask */
    /* struct statx_timestamp = { i64 tv_sec; u32 tv_nsec; i32 __reserved; } */
    for (const at of [64, 96, 112]) {                                     /* atime / ctime / mtime */
        buf.writeBigInt64LE(nowSec, at);
        buf.writeUInt32LE(0, at + 8);
    }
    writeBytes(mem, ptr, buf);
}

/* --------------------------------------------------------- procfs (synthetic)
 *
 * wasm 上没有内核，但 c6/std 里不少代码靠读 /proc 拿"进程自述"：
 * /proc/self/status 的 `Threads:`/`VmRSS:`、/proc/self/stat 的第 20 个字段、
 * /proc/self/maps 的内存布局、/proc/self/cmdline 的参数表、/proc/self/fd 的
 * 打开文件表……（rt.c6 还用 /proc/self/environ 实现 getenv，用
 * /proc/self/task/<tid>/comm 起线程名）。
 *
 * 这里给 guest 一棵**纯合成**的 /proc 子树：guest 路径归一化之后落在 `/proc`
 * 下面时才生效，任何情况下都不落真实 fs（未知的 /proc 路径是 -ENOENT，不是
 * "去宿主上找找看"）。内容按宿主当前的真实状态算（线性内存多大就报多大、
 * fd 表里有什么就列什么），不编随机数、不假装有内核没有的东西。
 *
 * 合成节点：
 *   /proc                          目录
 *   /proc/version                  0444 "Linux version 6.0.0-c6wasm …"
 *   /proc/cpuinfo                  0444 单核 wasm 虚拟 CPU（没有 x86 flags）
 *   /proc/meminfo                  0444 由线性内存字节数推出
 *   /proc/self                     目录
 *   /proc/self/status              0444 Name/Pid/PPid/Threads/VmSize/VmRSS/Uid/Gid…
 *   /proc/self/stat                0444 52 字段最小合法版
 *   /proc/self/maps                0444 一行 `… rw-p … [wasm-memory]`
 *   /proc/self/cmdline             0400 options.argv，NUL 分隔
 *   /proc/self/environ             0400 options.env，NUL 分隔
 *   /proc/self/exe                 符号链接 → 被加载的 .c6wasm 模块的绝对路径
 *   /proc/self/fd                  目录：'.' '..' + 当前已打开 fd 的数字名
 *   /proc/self/fd/<n>              符号链接 → 该 fd 指向的东西（fd 本身没有
 *                                  宿主 inode 号，所以目标是路径或 pipe:[n]）
 */

const PROC_PID = 1;
const PROC_PPID = 0;
/* comm 是编不出来的：guest 没有真正的可执行文件名（模块路径在 argv[0] 里，
 * 但 comm 在真机上也是 15 字节截断的基名，不同测试还共用一个宿主）。用固定
 * 名字比按测试名瞎编更诚实。 */
const PROC_COMM = 'c6app';

const PROC_DT_DIR = 4;
const PROC_DT_REG = 8;
const PROC_DT_LNK = 10;

/* 和 getuid/geteuid(102/107) 报同一个身份，status 里的 Uid/Gid 才不会自相矛盾。 */
function hostUid() {
    return typeof process.getuid === 'function' ? process.getuid() : 1000;
}

function hostGid() {
    return typeof process.getgid === 'function' ? process.getgid() : 1000;
}

/** 线性内存的总字节数——这台"机器"的全部内存就是它。 */
function guestMemoryBytes(state) {
    return state.memory && state.memory.buffer ? state.memory.buffer.byteLength : 0;
}

const procKB = (bytes) => Math.ceil(bytes / 1024);

/* ---- 各个合成文件的文本 ---- */

function procVersionText() {
    /* release 和 uname(63) 报的 6.0.0-c6wasm 保持一致，免得两份"内核版本"
     * 互相打架。 */
    return 'Linux version 6.0.0-c6wasm (c6c@wasm32) #1 wasm32 smp\n';
}

function procCpuinfoText() {
    /* 只有 1 个核（宿主是单线程的）。vendor_id/model name 明说这是 wasm32
     * 虚拟 CPU，flags 留空——这台机器确实没有 x86 指令集特性，列出来就是骗人。 */
    const lines = [
        'processor\t: 0',
        'vendor_id\t: c6wasm',
        'cpu family\t: 0',
        'model\t\t: 0',
        'model name\t: c6 wasm32 virtual CPU',
        'stepping\t: 0',
        'microcode\t: 0x0',
        'cpu MHz\t\t: 0.000',
        'cache size\t: 0 KB',
        'physical id\t: 0',
        'siblings\t: 1',
        'core id\t\t: 0',
        'cpu cores\t: 1',
        'flags\t\t:',
        'bogomips\t: 0.00',
        'address sizes\t: 32 bits physical, 32 bits virtual',
    ];
    return lines.join('\n') + '\n';
}

function procMeminfoText(state) {
    /* MemTotal = 整块线性内存；MemFree/MemAvailable = 0，因为它已经全部分给
     * guest 了（wasm 的 ArrayBuffer 是整块提交的，没有"空闲页"可回收）。 */
    const kb = procKB(guestMemoryBytes(state));
    const lines = [
        `MemTotal:\t${kb} kB`,
        'MemFree:\t0 kB',
        'MemAvailable:\t0 kB',
        'Buffers:\t0 kB',
        'Cached:\t0 kB',
        'SwapCached:\t0 kB',
        'Active:\t0 kB',
        'Inactive:\t0 kB',
        `AnonPages:\t${kb} kB`,
        'Mapped:\t0 kB',
        'Shmem:\t0 kB',
        'SwapTotal:\t0 kB',
        'SwapFree:\t0 kB',
        'Dirty:\t0 kB',
        'Writeback:\t0 kB',
        'Slab:\t0 kB',
        'SReclaimable:\t0 kB',
        'SUnreclaim:\t0 kB',
        'KernelStack:\t0 kB',
        'PageTables:\t0 kB',
        'CommitLimit:\t0 kB',
        `Committed_AS:\t${kb} kB`,
        'VmallocTotal:\t0 kB',
        'VmallocUsed:\t0 kB',
        'VmallocChunk:\t0 kB',
        'HugePages_Total:\t0',
        'HugePages_Free:\t0',
        'HugePages_Rsvd:\t0',
        'HugePages_Surp:\t0',
        'Hugepagesize:\t0 kB',
        'DirectMap4k:\t0 kB',
    ];
    return lines.join('\n') + '\n';
}

function procStatusText(state) {
    /* 字段格式 `<名字>:\t<值>`、行尾 \n，和 Linux 一致（读方会按这个切）。
     * 内存项按线性内存字节数算：VmSize == VmRSS == AnonPages，因为没有"已
     * 分配未驻留"的部分；VmExe/VmLib/VmStk 是 0，这台机器没有代码段/共享库/
     * 栈映射。Threads 恒为 1：宿主是单线程执行模型。 */
    const bytes = guestMemoryBytes(state);
    const kb = procKB(bytes);
    const uid = hostUid();
    const gid = hostGid();
    const fdSize = Math.max(64, state.fds.size);
    const lines = [
        `Name:\t${PROC_COMM}`,
        'Umask:\t0022',
        'State:\tR (running)',
        `Tgid:\t${PROC_PID}`,
        'Ngid:\t0',
        `Pid:\t${PROC_PID}`,
        `PPid:\t${PROC_PPID}`,
        'TracerPid:\t0',
        `Uid:\t${uid}\t${uid}\t${uid}\t${uid}`,
        `Gid:\t${gid}\t${gid}\t${gid}\t${gid}`,
        `FDSize:\t${fdSize}`,
        'NStgid:\t1',
        'NSpid:\t1',
        'NSpgid:\t1',
        'NSsid:\t1',
        'Groups:\t',
        `VmPeak:\t${kb} kB`,
        `VmSize:\t${kb} kB`,
        'VmLck:\t0 kB',
        'VmPin:\t0 kB',
        `VmHWM:\t${kb} kB`,
        `VmRSS:\t${kb} kB`,
        `RssAnon:\t${kb} kB`,
        'RssFile:\t0 kB',
        'RssShmem:\t0 kB',
        'VmData:\t0 kB',
        'VmStk:\t0 kB',
        'VmExe:\t0 kB',
        'VmLib:\t0 kB',
        'VmPTE:\t0 kB',
        'VmSwap:\t0 kB',
        'HugetlbPages:\t0 kB',
        'Threads:\t1',
        'SigQ:\t0/0',
        'SigPnd:\t0000000000000000',
        'ShdPnd:\t0000000000000000',
        'SigBlk:\t0000000000000000',
        'SigIgn:\t0000000000000000',
        'SigCgt:\t0000000000000000',
        'CapInh:\t0000000000000000',
        'CapPrm:\t0000000000000000',
        'CapEff:\t0000000000000000',
        'CapBnd:\t000001ffffffffff',
        'CapAmb:\t0000000000000000',
        'NoNewPrivs:\t0',
        'Seccomp:\t0',
        'Speculation_Store_Bypass:\tnot vulnerable',
        'Cpus_allowed:\t1',
        'Cpus_allowed_list:\t0',
        'Mems_allowed:\t00000001',
        'Mems_allowed_list:\t0',
        'voluntary_ctxt_switches:\t0',
        'nonvoluntary_ctxt_switches:\t0',
    ];
    return lines.join('\n') + '\n';
}

function procStatText(state) {
    /* /proc/self/stat 的 52 个字段（include/linux/sched.h 的顺序）。按空格切
     * 的读取方要能拿到正确下标：0=pid、1=(comm)、2=state、3=ppid。
     * vsize/rss 用线性内存（rss 换算成 4096 字节的页），start_brk 就是
     * brk(12) 的起点，startcode/endcode/start_data/end_data 都落在数据段起点
     * 上（这台机器只有一个段）；arg/env 区没有放进 guest 内存，所以是 0。 */
    const bytes = guestMemoryBytes(state);
    const rssPages = Math.ceil(bytes / 4096);
    const codeStart = DEFAULT_HEAP_BASE;
    const brkStart = state.heapBase || DEFAULT_HEAP_BASE;
    const fields = [
        String(PROC_PID),        /* 1  pid */
        `(${PROC_COMM})`,        /* 2  comm */
        'R',                     /* 3  state */
        String(PROC_PPID),       /* 4  ppid */
        '1',                     /* 5  pgrp */
        '1',                     /* 6  session */
        '0',                     /* 7  tty_nr */
        '0',                     /* 8  tpgid */
        '0',                     /* 9  flags */
        '0', '0', '0', '0',      /* 10..13 minflt cminflt majflt cmajflt */
        '0', '0', '0', '0',      /* 14..17 utime stime cutime cstime */
        '20', '0',               /* 18..19 priority nice */
        '1',                     /* 20 num_threads（单线程） */
        '0',                     /* 21 itrealvalue */
        '0',                     /* 22 starttime */
        String(bytes),           /* 23 vsize */
        String(rssPages),        /* 24 rss（页数） */
        '18446744073709551615',  /* 25 rsslim = RLIM_INFINITY */
        String(codeStart),       /* 26 startcode */
        String(codeStart),       /* 27 endcode */
        '0', '0', '0',           /* 28..30 startstack kstkesp kstkeip */
        '0', '0', '0', '0',      /* 31..34 signal blocked sigignore sigcatch */
        '0', '0', '0',           /* 35..37 wchan nswap cnswap */
        '17', '0', '0', '0',     /* 38..41 exit_signal processor rt_priority policy */
        '0', '0', '0',           /* 42..44 delayacct_blkio_ticks guest_time cguest_time */
        String(codeStart),       /* 45 start_data */
        String(codeStart),       /* 46 end_data */
        String(brkStart),        /* 47 start_brk */
        '0', '0',                /* 48..49 arg_start arg_end */
        '0', '0',                /* 50..51 env_start env_end */
        '0',                     /* 52 exit_code */
    ];
    return fields.join(' ') + '\n';
}

function procMapsText(state) {
    /* wasm 线性内存没有宿主虚拟地址，所以这里给一段"从 0x10000（64 KiB 空指针
     * 洞之后）开始、长度等于线性内存"的映射，格式和 /proc/self/maps 一致。 */
    const bytes = guestMemoryBytes(state);
    const start = DEFAULT_HEAP_BASE;
    const end = start + Math.max(bytes, PAGE);
    const hex = (value) => (value >>> 0).toString(16).padStart(8, '0');
    return `${hex(start)}-${hex(end)} rw-p 00000000 00:00 0 [wasm-memory]\n`;
}

function procCmdlineBuffer(state) {
    /* 和内核一样：每个参数以 \0 结尾；没有 argv 就是空文件。 */
    if (!state.argv || state.argv.length === 0) return Buffer.alloc(0);
    return Buffer.from(`${state.argv.join('\0')}\0`, 'utf8');
}

function procEnvironBuffer(state) {
    /* rt.c6 的 getenv 读的就是这个文件；宿主给了 env 才非空（run-c6wasm.mjs
     * 不传 env，所以默认空文件 —— 和"guest 环境为空"是一致的）。 */
    const pairs = Object.entries(state.env || {}).map(([name, value]) => `${name}=${value}`);
    if (pairs.length === 0) return Buffer.alloc(0);
    return Buffer.from(`${pairs.join('\0')}\0`, 'utf8');
}

/* ---- 节点表：路径 → 内容生成器 / 符号链接目标 ---- */

/* 内容是**打开那一刻**的快照（内存大小、fd 表、argv 都可能变），所以这里是
 * 生成函数而不是常量。 */
const PROC_FILES = new Map([
    ['/proc/version', { mode: 0o100444, bytes: () => Buffer.from(procVersionText(), 'utf8') }],
    ['/proc/cpuinfo', { mode: 0o100444, bytes: () => Buffer.from(procCpuinfoText(), 'utf8') }],
    ['/proc/meminfo', { mode: 0o100444, bytes: (state) => Buffer.from(procMeminfoText(state), 'utf8') }],
    ['/proc/self/status', { mode: 0o100444, bytes: (state) => Buffer.from(procStatusText(state), 'utf8') }],
    ['/proc/self/stat', { mode: 0o100444, bytes: (state) => Buffer.from(procStatText(state), 'utf8') }],
    ['/proc/self/maps', { mode: 0o100444, bytes: (state) => Buffer.from(procMapsText(state), 'utf8') }],
    ['/proc/self/cmdline', { mode: 0o100400, bytes: (state) => procCmdlineBuffer(state) }],
    ['/proc/self/environ', { mode: 0o100400, bytes: (state) => procEnvironBuffer(state) }],
]);

const PROC_DIRS = ['/proc', '/proc/self', '/proc/self/fd'];

/** 合成 inode 号：按路径哈希出稳定的小整数（同路径每次都同一个号），
 *  0x400000 前缀避开真实 fs 的 ino 区间。 */
function procIno(abs) {
    let hash = 0x811c9dc5;
    for (let i = 0; i < abs.length; i++) {
        hash ^= abs.charCodeAt(i);
        hash = Math.imul(hash, 0x01000193) >>> 0;
    }
    return 0x400000 + (hash % 0x3fffff);
}

/** "/proc/self/exe" 这个"可执行文件"就是被加载的 .c6wasm 模块。 */
function procExePath(state) {
    if (state.modulePath) return state.modulePath;
    if (state.argv && state.argv.length) return String(state.argv[0]);
    return '/c6wasm/app';
}

/** /proc/self/fd/<n> 指向的东西：合成节点报自己的 guest 路径，宿主文件报它的
 *  绝对路径，管道/字符设备没有路径，只能报一个能让人看出是什么的字符串。 */
function procFdTarget(state, fd) {
    const entry = state.fds.get(fd);
    if (!entry) return null;
    if (entry.procPath) return entry.procPath;
    if (entry.hostPath) return entry.hostPath;
    switch (entry.kind) {
        case 'stdin':
        case 'stdout':
        case 'stderr':
        case 'pipe-read':
        case 'pipe-write':
            /* guest 没有内核 inode 命名空间，方括号里给 fd 号（同一进程内唯一）。 */
            return `pipe:[${fd}]`;
        case 'random':
            return '/dev/urandom';
        default:
            return `anon_inode:[c6wasm-${entry.kind}]`;
    }
}

/** 符号链接节点的目标；不是符号链接就 null（readlink 要给 -EINVAL）。 */
function procfsLinkTarget(state, abs) {
    if (abs === '/proc/self/exe') return procExePath(state);
    const match = /^\/proc\/self\/fd\/(\d+)$/.exec(abs);
    if (match) return procFdTarget(state, Number(match[1]));
    return null;
}

function procFdStatInfo(state, fd) {
    const entry = state.fds.get(fd);
    if (!entry) return null;
    if (entry.procPath) {
        const info = procfsStatInfo(state, entry.procPath, true);
        if (info) return info;
    }
    if (entry.hostPath) {
        try {
            return hostStatInfo(fs.statSync(entry.hostPath));
        } catch {
            /* 宿主那边没了：往下退回按 fd 类型报。 */
        }
    }
    if (entry.kind === 'dir') {
        return { mode: 0o040555, size: 4096, ino: procIno(entry.procPath || '/proc/self/fd'), nlink: 2 };
    }
    if (entry.kind === 'pipe-read' || entry.kind === 'pipe-write') {
        return { mode: 0o010600, size: 0, ino: procIno(`pipe:${fd}`), nlink: 1 };
    }
    if (entry.kind === 'random') {
        return { mode: 0o020666, size: 0, ino: procIno('/dev/urandom'), nlink: 1 };
    }
    if (entry.kind === 'file') {
        return { mode: 0o100644, size: entry.data ? entry.data.length : 0, ino: procIno(String(fd)), nlink: 1 };
    }
    /* stdio：guest 的 0/1/2 就是宿主进程的同号 fd，直接 fstat 它是最诚实的
     * 答案（重定向到文件就是普通文件，接管道就是 FIFO）。 */
    try {
        return hostStatInfo(fs.fstatSync(fd));
    } catch {
        return { mode: 0o010600, size: 0, ino: procIno(`stdio:${fd}`), nlink: 1 };
    }
}

/** 归一化后的 guest 绝对路径 → 合成节点；不是 /proc 下的就 null（= 未命中）。 */
function procfsNodeAt(state, abs) {
    const file = PROC_FILES.get(abs);
    if (file) return { kind: 'file', path: abs, file };
    if (procfsLinkTarget(state, abs) !== null) return { kind: 'link', path: abs };
    if (PROC_DIRS.includes(abs)) return { kind: 'dir', path: abs };
    return null;
}

/** 合成节点的 struct stat 信息；节点不存在返回 null。 */
function procfsStatInfo(state, abs, follow = true) {
    const node = procfsNodeAt(state, abs);
    if (!node) return null;
    if (node.kind === 'dir') {
        return { mode: 0o040555, size: 4096, ino: procIno(abs), nlink: 2, blksize: 4096 };
    }
    if (node.kind === 'file') {
        const bytes = node.file.bytes(state);
        return { mode: node.file.mode, size: bytes.length, ino: procIno(abs), nlink: 1, blksize: 4096 };
    }
    const target = procfsLinkTarget(state, abs);
    if (!follow) {
        return { mode: 0o120555, size: Buffer.byteLength(target, 'utf8'), ino: procIno(abs), nlink: 1 };
    }
    if (abs === '/proc/self/exe') {
        return { mode: 0o100555, size: state.moduleSize || 0, ino: procIno(abs), nlink: 1 };
    }
    return procFdStatInfo(state, Number(abs.slice('/proc/self/fd/'.length)));
}

/** 目录条目（含 '.' '..'，d_type 用 DT_* 号，和 sysGetdents64 的口径一致）。 */
function procDirEntries(state, abs) {
    const dot = [{ name: '.', type: PROC_DT_DIR }, { name: '..', type: PROC_DT_DIR }];
    if (abs === '/proc') {
        return [
            ...dot,
            { name: 'self', type: PROC_DT_DIR },
            { name: 'version', type: PROC_DT_REG },
            { name: 'cpuinfo', type: PROC_DT_REG },
            { name: 'meminfo', type: PROC_DT_REG },
        ];
    }
    if (abs === '/proc/self') {
        return [
            ...dot,
            { name: 'status', type: PROC_DT_REG },
            { name: 'stat', type: PROC_DT_REG },
            { name: 'maps', type: PROC_DT_REG },
            { name: 'cmdline', type: PROC_DT_REG },
            { name: 'environ', type: PROC_DT_REG },
            { name: 'exe', type: PROC_DT_LNK },
            { name: 'fd', type: PROC_DT_DIR },
        ];
    }
    if (abs === '/proc/self/fd') {
        /* 内核里 fd 条目是符号链接（DT_LNK），这里照做。 */
        const fds = [...state.fds.keys()].sort((a, b) => a - b);
        return [...dot, ...fds.map((fd) => ({ name: String(fd), type: PROC_DT_LNK }))];
    }
    return null;
}

/** 折叠 `.`/`..`/重复斜杠，去掉尾部斜杠（posix 语义，和宿主无关）。 */
function normalizeGuestPath(abs) {
    let path = nodePath.posix.normalize(abs);
    if (path.length > 1 && path.endsWith('/')) path = path.slice(0, -1);
    return path;
}

function isProcGuestPath(abs) {
    return abs === '/proc' || abs.startsWith('/proc/');
}

/** 相对路径的 procfs 基点：只有"虚拟 cwd"（chdir 进过 /proc）和 procfs 目录
 *  fd 才有；其余基点是真实目录，相对路径不可能是 /proc 下面的。 */
function procfsBase(state, dirfd) {
    if (dirfd === AT_FDCWD || dirfd === undefined) {
        return state.cwdHost === null ? state.guestCwd : null;
    }
    const entry = state.fds.get(dirfd);
    if (!entry) return null;
    if (entry.kind === 'dir' && entry.procPath) return entry.procPath;
    return null;
}

/**
 * (dirfd, guest 路径) → 合成 procfs 节点。
 *
 * 返回 null = 这条路径不在 /proc 下，调用方照常走真实 fs；
 * 返回 `{ err }` = 是 /proc 下的路径但这个节点不存在（**不能**回退到真实 fs）；
 * 返回 `{ kind, path, node }` = 命中合成节点。
 */
function procfsResolve(state, dirfd, guestPath) {
    if (typeof guestPath !== 'string' || guestPath === '') return null;
    let abs;
    if (guestPath.startsWith('/')) {
        abs = normalizeGuestPath(guestPath);
    } else {
        const base = procfsBase(state, dirfd);
        if (base === null) return null;
        abs = normalizeGuestPath(`${base}/${guestPath}`);
    }
    if (!isProcGuestPath(abs)) return null;
    const node = procfsNodeAt(state, abs);
    if (!node) return { err: -E.NOENT };
    return { kind: node.kind, path: abs, node };
}

/**
 * 打开一个合成节点：普通文件把"打开时的快照"放进 `data` + `shared.pos`
 * （read/lseek/fstat 走的就是现有那条 file 路径），目录按现有 dir 机制放进
 * `dirents`。合成文件在真实系统里也是 0444/0400，所以写一律 -EACCES。
 * `procfs: true` + `hostPath: null` 是"这条 fd 不属于宿主 fs"的标记。
 */
function openProcfs(state, proc, flags) {
    const access = flags & O_ACCMODE;
    if (access === O_WRONLY || access === O_RDWR) return -E.ACCES;
    if ((flags & O_CREAT) && (flags & O_EXCL)) return -E.EXIST;
    if (proc.kind === 'link') {
        /* 跟随符号链接重新打开 exe 镜像 / 另一个 fd 的底层文件：宿主没有
         * "按 fd 重新打开"的语义，给 -EACCES 而不是编一个 fd 出来。 */
        return -E.ACCES;
    }
    if ((flags & O_DIRECTORY) && proc.kind !== 'dir') return -E.NOTDIR;
    const fd = allocFd(state);
    if (proc.kind === 'dir') {
        state.fds.set(fd, {
            fd,
            kind: 'dir',
            procfs: true,
            procPath: proc.path,
            hostPath: null,
            dirents: procDirEntries(state, proc.path) || [],
            shared: { pos: 0 },
            flags,
            readable: true,
            writable: false,
        });
        return fd;
    }
    const data = proc.node.file.bytes(state);
    state.fds.set(fd, {
        fd,
        kind: 'file',
        virtual: true,
        procfs: true,
        procPath: proc.path,
        procMode: proc.node.file.mode,
        hostPath: null,
        data,
        size: data.length,
        shared: { pos: flags & O_APPEND ? data.length : 0 },
        flags,
        readable: true,
        writable: false,
    });
    return fd;
}

/* ---------------------------------------------------------------- syscalls */

function sysRead(state, p) {
    const mem = memOf(state);
    const fd = asI32(p[0]);
    const ptr = asU32(p[1]);
    const count = asU32(p[2]);
    const entry = state.fds.get(fd);
    if (!entry) return -E.BADF;
    if (!entry.readable) return -E.BADF;
    if (count > 0x7ffffff0) return -E.INVAL;
    if (entry.kind === 'stdin') {
        const remaining = state.stdin.length - state.stdinPos;
        if (remaining <= 0) return 0;
        const n = Math.min(count, remaining);
        writeBytes(mem, ptr, state.stdin.subarray(state.stdinPos, state.stdinPos + n));
        state.stdinPos += n;
        return n;
    }
    if (entry.kind === 'pipe-read') {
        const shared = entry.shared;
        if (shared.data.length === 0) return shared.writeClosed ? 0 : -E.AGAIN;
        const n = Math.min(count, shared.data.length);
        writeBytes(mem, ptr, shared.data.subarray(0, n));
        shared.data = shared.data.subarray(n);
        return n;
    }
    if (entry.kind === 'random') {
        /* /dev/urandom：要多少给多少，永不 EOF、永不阻塞。 */
        if (count === 0) return 0;
        if (count > 0x7ffffff0) return -E.INVAL;
        writeBytes(mem, ptr, crypto.randomFillSync(Buffer.alloc(count)));
        return count;
    }
    if (entry.kind === 'dir') return -E.ISDIR;
    if (entry.kind === 'file') {
        const pos = entry.shared.pos;
        const n = Math.min(count, entry.data.length - pos);
        if (n <= 0) return 0;
        writeBytes(mem, ptr, entry.data.subarray(pos, pos + n));
        entry.shared.pos = pos + n;
        return n;
    }
    return -E.BADF;
}

function sysWrite(state, p) {
    const mem = memOf(state);
    const fd = asI32(p[0]);
    const ptr = asU32(p[1]);
    const count = asU32(p[2]);
    if (count > 0x7ffffff0) return -E.INVAL;
    const bytes = readBytes(mem, ptr, count);
    const entry = state.fds.get(fd);
    if (!entry) return -E.BADF;
    if (!entry.writable) return -E.BADF;
    if (entry.kind === 'stdout') {
        state.stdout.push(Buffer.from(bytes));
        emit(state, 1, Buffer.from(bytes));
        return count;
    }
    if (entry.kind === 'stderr') {
        state.stderr.push(Buffer.from(bytes));
        emit(state, 2, Buffer.from(bytes));
        return count;
    }
    if (entry.kind === 'pipe-write') {
        const shared = entry.shared;
        if (shared.readClosed) return -E.PIPE;
        shared.data = Buffer.concat([shared.data, Buffer.from(bytes)]);
        return count;
    }
    if (entry.kind === 'file') {
        const pos = entry.shared.pos;
        const need = pos + count;
        if (need > entry.data.length) {
            const grown = Buffer.alloc(Math.max(need, entry.data.length * 2, 4096));
            entry.data.copy(grown, 0);
            entry.data = grown;
        }
        Buffer.from(bytes).copy(entry.data, pos);
        entry.shared.pos = need;
        entry.size = Math.max(entry.size, need);
        try {
            fs.writeFileSync(entry.hostPath, entry.data.subarray(0, entry.size));
        } catch (error) {
            return hostErrno(error);
        }
        return count;
    }
    return -E.BADF;
}

function closeEntry(entry) {
    if (entry.kind === 'pipe-read') entry.shared.readClosed = true;
    if (entry.kind === 'pipe-write') entry.shared.writeClosed = true;
}

function sysClose(state, p) {
    const fd = asI32(p[0]);
    const entry = state.fds.get(fd);
    if (!entry) return -E.BADF;
    if (fd <= 2) {
        /* Closing stdio is legal; keep the sink so later diagnostics still work. */
        entry.writable = false;
        entry.readable = false;
        return 0;
    }
    closeEntry(entry);
    state.fds.delete(fd);
    return 0;
}

function sysBrk(state, p) {
    memOf(state);
    const raw = asI64(p[0]);
    if (raw <= 0n) return state.heapEnd;
    if (raw > 0xffffffffn) return -E.NOMEM;
    const requested = Number(raw);
    if (requested < state.heapBase) return state.heapEnd;
    if (requested === state.heapEnd) return state.heapEnd;
    if (!ensureMemory(state, requested)) return -E.NOMEM;
    state.heapEnd = requested;
    return state.heapEnd;
}

function sysMmap(state, p) {
    memOf(state);
    const length = asU32(p[1]);
    const flags = asI32(p[3]);
    const MAP_ANONYMOUS = 0x20;
    const MAP_PRIVATE = 0x02;
    const MAP_FIXED = 0x10;
    if (!(flags & MAP_ANONYMOUS)) return -E.NOSYS;
    if (flags & MAP_FIXED) return -E.NOSYS;
    if (!(flags & MAP_PRIVATE)) return -E.NOSYS;
    const size = alignUp(Math.max(length, 4096), 4096);
    const base = alignUp(state.heapEnd, 4096);
    const end = base + size;
    if (!ensureMemory(state, end)) return -E.NOMEM;
    state.heapEnd = end;
    return base;
}

function sysMunmap(state, p) {
    /* Bump allocation: unmapping is a no-op (memory is never handed back). */
    void state;
    void p;
    return 0;
}

function sysNanosleep(state, p) {
    const mem = memOf(state);
    const req = asU32(p[0]);
    const rem = asU32(p[1]);
    const sec = readI64(mem, req);
    const nsec = readI64(mem, req + 8);
    let ms = 0;
    if (sec > 0n || nsec > 0n) {
        const totalNs = sec * 1000000000n + nsec;
        ms = totalNs <= 0n ? 0 : Number(totalNs / 1000000n) + (totalNs % 1000000n > 0n ? 1 : 0);
    }
    if (rem !== 0) {
        writeU64(mem, rem, 0);
        writeU64(mem, rem + 8, 0);
    }
    sleepSync(ms);
    return 0;
}

function sysClockGettime(state, p) {
    const mem = memOf(state);
    const clockId = asI32(p[0]);
    const tp = asU32(p[1]);
    if (tp === 0) return -E.FAULT;
    let sec;
    let nsec;
    if (clockId === 0) {
        /* CLOCK_REALTIME */
        const nowMs = Date.now();
        sec = BigInt(Math.floor(nowMs / 1000));
        nsec = BigInt((nowMs % 1000) * 1000000);
    } else if (clockId === 1 || clockId === 4 || clockId === 6 || clockId === 7) {
        /* MONOTONIC / MONOTONIC_RAW / MONOTONIC_COARSE / BOOTTIME */
        const ns = process.hrtime.bigint();
        sec = ns / 1000000000n;
        nsec = ns % 1000000000n;
    } else if (clockId === 2 || clockId === 3) {
        /* PROCESS_CPUTIME_ID / THREAD_CPUTIME_ID: wall time as an upper bound */
        const ns = process.hrtime.bigint();
        sec = ns / 1000000000n;
        nsec = ns % 1000000000n;
    } else {
        return -E.INVAL;
    }
    writeU64(mem, tp, sec);
    writeU64(mem, tp + 8, nsec);
    return 0;
}

function sysGettimeofday(state, p) {
    const mem = memOf(state);
    const tv = asU32(p[0]);
    const tz = asU32(p[1]);
    const nowMs = Date.now();
    if (tv !== 0) {
        writeU64(mem, tv, BigInt(Math.floor(nowMs / 1000)));
        writeU64(mem, tv + 8, BigInt((nowMs % 1000) * 1000));
    }
    if (tz !== 0) {
        writeBytes(mem, tz, Buffer.alloc(8));
    }
    return 0;
}

/* 7 poll(struct pollfd *fds, nfds_t nfds, int timeout)
 *
 * 返回：>=0 就绪的 fd 个数（0 = 超时），失败 -errno。
 *
 * 单线程宿主没有内核级事件队列，但"有没有数据"必须是真的，否则
 * std/os、std/net 里的轮询循环会空转或提前处理。就绪口径：
 *   - 普通文件 / 目录 fd：恒 POLLIN|POLLOUT（读写都不阻塞）；
 *   - stdout/stderr：恒 POLLOUT；
 *   - stdin（字节源）：还有字节 → POLLIN；读完了 → POLLIN|POLLHUP（read 立刻 0）；
 *   - pipe 读端：有数据 → POLLIN；写端关了 → 再加 POLLHUP（EOF 也算就绪）；
 *   - pipe 写端：读端没关 → POLLOUT；读端关了 → POLLERR（write 会给 -EPIPE）；
 *   - 没有这个 fd → POLLNVAL，并且和内核一样算"就绪"。
 * revents 只放请求过的 POLLIN/POLLOUT，加上内核无条件上报的
 * POLLERR|POLLHUP|POLLNVAL。没有任何就绪时按 timeout 睡（上限
 * MAX_SLEEP_MS = 1s，宿主的 poll 永远不挂死），然后返回 0。
 */
function pollMask(state, fd) {
    const entry = state.fds.get(fd);
    if (!entry) return POLLNVAL;
    switch (entry.kind) {
        case 'stdout':
        case 'stderr':
            return POLLOUT;
        case 'stdin':
            return state.stdinPos < state.stdin.length ? POLLIN : POLLIN | POLLHUP;
        case 'file':
        case 'dir':
            return POLLIN | POLLOUT;
        case 'random':
            return POLLIN | POLLOUT;   /* /dev/urandom 恒可读 */
        case 'pipe-read':
            if (entry.shared.data.length > 0) return POLLIN;
            return entry.shared.writeClosed ? POLLIN | POLLHUP : 0;
        case 'pipe-write':
            return entry.shared.readClosed ? POLLERR : POLLOUT;
        default:
            return 0;
    }
}

function sysPoll(state, p) {
    const mem = memOf(state);
    const fdsPtr = asU32(p[0]);
    const nfds = asI32(p[1]);
    const timeout = asI32(p[2]);
    if (nfds < 0) return -E.INVAL;
    let ready = 0;
    for (let i = 0; i < nfds; i++) {
        const base = fdsPtr + i * 8;
        const fd = readI32(mem, base);
        const events = readU16(mem, base + 4);
        const raw = pollMask(state, fd);
        const revents = raw === POLLNVAL
            ? POLLNVAL
            : (raw & events) | (raw & (POLLERR | POLLHUP | POLLNVAL));
        writeU16(mem, base + 6, revents);
        if (revents !== 0) ready++;
    }
    if (ready > 0) return ready;
    sleepSync(timeout < 0 ? MAX_SLEEP_MS : Math.min(timeout, MAX_SLEEP_MS));
    return 0;
}

function sysExit(state, p) {
    void state;
    throw new GuestExit(asI32(p[0]), `guest called exit(${asI32(p[0])})`);
}

function sysExitGroup(state, p) {
    void state;
    throw new GuestExit(asI32(p[0]), `guest called exit_group(${asI32(p[0])})`);
}

function sysGetpid(state, p) {
    void state;
    void p;
    return 1;
}

function sysGettid(state, p) {
    void state;
    void p;
    return 1;
}

function sysSetTidAddress(state, p) {
    void state;
    void p;
    return 0;
}

function sysArchPrctl(state, p) {
    void state;
    void p;
    return 0;
}

function sysKill(state, p) {
    const pid = asI32(p[0]);
    const sig = asI32(p[1]);
    if (pid !== 0 && pid !== 1 && pid !== -1) return -E.SRCH;
    if (sig === 0) return 0;
    /* No signal machinery: a terminating signal is a real exit, as in c6os. */
    throw new GuestExit((128 + (sig & 0x7f)) & 0xff, `guest killed itself with signal ${sig}`);
}

function sysSetrlimit(state, p) {
    const mem = memOf(state);
    const ptr = asU32(p[1]);
    if (ptr !== 0) {
        writeU64(mem, ptr, 0xffffffffffffffffn);
        writeU64(mem, ptr + 8, 0xffffffffffffffffn);
    }
    return 0;
}

function sysPrlimit64(state, p) {
    const mem = memOf(state);
    const oldPtr = asU32(p[3]);
    if (oldPtr !== 0) {
        writeU64(mem, oldPtr, 0xffffffffffffffffn);
        writeU64(mem, oldPtr + 8, 0xffffffffffffffffn);
    }
    return 0;
}

function sysGetcwd(state, p) {
    const mem = memOf(state);
    const buf = asU32(p[0]);
    const size = asU32(p[1]);
    const cwd = state.guestCwd;
    const need = Buffer.byteLength(cwd, 'utf8') + 1;
    if (size < need) return -E.RANGE;
    writeCString(mem, buf, cwd);
    return need;
}

function sysPipe(state, p) {
    const mem = memOf(state);
    const ptr = asU32(p[0]);
    const shared = { data: Buffer.alloc(0), readClosed: false, writeClosed: false };
    const rfd = allocFd(state);
    state.fds.set(rfd, { fd: rfd, kind: 'pipe-read', shared, readable: true, writable: false, flags: 0 });
    const wfd = allocFd(state);
    state.fds.set(wfd, { fd: wfd, kind: 'pipe-write', shared, readable: false, writable: true, flags: 1 });
    writeU32(mem, ptr, rfd);
    writeU32(mem, ptr + 4, wfd);
    return 0;
}

function sysDup(state, p) {
    const fd = asI32(p[0]);
    const entry = state.fds.get(fd);
    if (!entry) return -E.BADF;
    const target = allocFd(state);
    state.fds.set(target, { ...entry, fd: target });
    return target;
}

function sysDup2(state, p) {
    const oldFd = asI32(p[0]);
    const newFd = asI32(p[1]);
    const entry = state.fds.get(oldFd);
    if (!entry) return -E.BADF;
    if (newFd < 0) return -E.BADF;
    if (oldFd === newFd) return newFd;
    const existing = state.fds.get(newFd);
    if (existing) closeEntry(existing);
    state.fds.set(newFd, { ...entry, fd: newFd });
    return newFd;
}

function sysFcntl(state, p) {
    const fd = asI32(p[0]);
    const cmd = asI32(p[1]);
    const entry = state.fds.get(fd);
    if (!entry) return -E.BADF;
    switch (cmd) {
        case 0: /* F_DUPFD */
        case 1030: /* F_DUPFD_CLOEXEC */
            return sysDup(state, p);
        case 1: /* F_GETFD */
            return 0;
        case 2: /* F_SETFD */
            return 0;
        case 3: /* F_GETFL */
            return entry.flags || 0;
        case 4: /* F_SETFL */
            return 0;
        default:
            return -E.INVAL;
    }
}

function sysIoctl(state, p) {
    const mem = memOf(state);
    const fd = asI32(p[0]);
    const request = asU32(p[1]) & 0xffffffff;
    const argp = asU32(p[2]);
    const entry = state.fds.get(fd);
    if (!entry) return -E.BADF;
    if (request === 0x5413) {
        /* TIOCGWINSZ: 24x80 character cell */
        const buf = Buffer.alloc(8);
        buf.writeUInt16LE(24, 0);
        buf.writeUInt16LE(80, 2);
        writeBytes(mem, argp, buf);
        return 0;
    }
    if (request === 0x541b) {
        /* FIONREAD */
        let available = 0;
        if (entry.kind === 'stdin') available = Math.max(0, state.stdin.length - state.stdinPos);
        else if (entry.kind === 'file') available = Math.max(0, entry.data.length - entry.shared.pos);
        else if (entry.kind === 'pipe-read') available = entry.shared.data.length;
        writeI32(mem, argp, available);
        return 0;
    }
    if (request === 0x5401) {
        /* TCGETS */
        writeBytes(mem, argp, Buffer.alloc(60));
        return 0;
    }
    return -E.NOTTY;
}

/* 8 lseek(int fd, off_t offset, int whence)
 *
 * 返回新的绝对位置（>=0），失败 -errno。
 *
 * 目录 fd 也有自己的读位置（`shared.pos`，和 getdents64 共用同一个游标），
 * SEEK_END 就是"条目表末尾"——`rewinddir(3)` 走的正是 `lseek(fd, 0, SEEK_SET)`，
 * 以前目录 fd 没有 `shared` 字段，这个调用会直接抛 TypeError。
 */
function sysLseek(state, p) {
    const fd = asI32(p[0]);
    const offset = asI64(p[1]);
    const whence = asI32(p[2]);
    const entry = state.fds.get(fd);
    if (!entry) return -E.BADF;
    if (entry.kind === 'pipe-read' || entry.kind === 'pipe-write') return -E.SPIPE;
    if (entry.kind === 'stdin' || entry.kind === 'stdout' || entry.kind === 'stderr') return -E.SPIPE;
    /* /dev/urandom 用的是内核的 noop_llseek：忽略偏移，恒返回 0（没有文件位置
     * 可跟踪，也不需要）。 */
    if (entry.kind === 'random') return 0;
    if (entry.kind !== 'file' && entry.kind !== 'dir') return -E.BADF;
    const size = entry.kind === 'dir' ? entry.dirents.length : entry.data.length;
    let base;
    if (whence === 0) base = 0;
    else if (whence === 1) base = entry.shared.pos;
    else if (whence === 2) base = size;
    else return -E.INVAL;
    const next = base + Number(offset);
    if (next < 0) return -E.INVAL;
    entry.shared.pos = next;
    return next;
}

function sysFstat(state, p) {
    const fd = asI32(p[0]);
    const statPtr = asU32(p[1]);
    const entry = state.fds.get(fd);
    if (!entry) return -E.BADF;
    /* 合成 /proc 的 fd 不属于宿主 fs：size 用打开时的快照（和 read 能读到的
     * 字节数一致），目录报 S_IFDIR。 */
    if (entry.procfs) {
        if (entry.kind === 'file') {
            writeStat(state, statPtr, {
                mode: entry.procMode || 0o100444,
                size: entry.data.length,
                ino: procIno(entry.procPath),
                nlink: 1,
                blksize: 4096,
            });
        } else {
            writeStat(state, statPtr, {
                mode: 0o040555,
                size: 4096,
                ino: procIno(entry.procPath),
                nlink: 2,
                blksize: 4096,
            });
        }
        return 0;
    }
    if (entry.kind === 'file') {
        try {
            writeStat(state, statPtr, hostStatInfo(fs.statSync(entry.hostPath)));
        } catch {
            writeStat(state, statPtr, { mode: 0o100644, size: entry.data.length });
        }
        return 0;
    }
    if (entry.kind === 'dir') {
        try {
            writeStat(state, statPtr, hostStatInfo(fs.statSync(entry.hostPath)));
        } catch {
            writeStat(state, statPtr, { mode: 0o040755, size: 4096 });
        }
        return 0;
    }
    if (entry.kind === 'pipe-read' || entry.kind === 'pipe-write') {
        writeStat(state, statPtr, { mode: 0o010600, size: 0 });
        return 0;
    }
    writeStat(state, statPtr, { mode: 0o020666, size: 0 });
    return 0;
}

/* 4 stat / 5 fstat / 6 lstat / 262 newfstatat：同一套 struct stat 写回
 * （144 字节，x86-64 布局），返回 0 或 -errno。lstat 与带
 * AT_SYMLINK_NOFOLLOW 的 newfstatat 用 lstatSync（不跟随符号链接），
 * 其余跟随——和内核一致。
 */
function statAt(state, dirfd, pathPtr, statPtr, flags, follow = true) {
    const mem = memOf(state);
    const guestPath = readCString(mem, pathPtr);
    if (guestPath === '' && (flags & AT_EMPTY_PATH)) return sysFstat(state, [dirfd, statPtr]);
    const proc = procfsResolve(state, dirfd, guestPath);
    if (proc) {
        if (proc.err) return proc.err;
        const info = procfsStatInfo(state, proc.path, follow && !(flags & AT_SYMLINK_NOFOLLOW));
        if (!info) return -E.NOENT;
        writeStat(state, statPtr, info);
        return 0;
    }
    const resolved = resolveGuestPath(state, dirfd, guestPath);
    if (resolved.err) return resolved.err;
    let st;
    try {
        st = follow && !(flags & AT_SYMLINK_NOFOLLOW)
            ? fs.statSync(resolved.host)
            : fs.lstatSync(resolved.host);
    } catch (error) {
        return hostErrno(error);
    }
    writeStat(state, statPtr, hostStatInfo(st));
    return 0;
}

function sysStat(state, p) {
    /* x86-64 stat(path, statbuf) == newfstatat(AT_FDCWD, path, statbuf, 0) */
    return statAt(state, AT_FDCWD, asU32(p[0]), asU32(p[1]), 0);
}

function sysLstat(state, p) {
    return statAt(state, AT_FDCWD, asU32(p[0]), asU32(p[1]), AT_SYMLINK_NOFOLLOW, false);
}

function sysNewfstatat(state, p) {
    return statAt(state, asI32(p[0]), asU32(p[1]), asU32(p[2]), asI32(p[3]));
}

function sysOpenat(state, p) {
    const mem = memOf(state);
    const dirfd = asI32(p[0]);
    const pathPtr = asU32(p[1]);
    const flags = asI32(p[2]);
    const guestPath = readCString(mem, pathPtr);
    /* 虚拟字符设备：/dev/urandom 与 /dev/random。宿主自己就是"操作系统"，
     * 这两个设备用 node 的密码学随机源真实现（std/encoding/random 打开的就是
     * /dev/urandom，不是 getrandom(318)）。只支持只读打开。 */
    if (guestPath === '/dev/urandom' || guestPath === '/dev/random') {
        if ((flags & O_ACCMODE) === O_WRONLY || (flags & O_ACCMODE) === O_RDWR) return -E.ACCES;
        const fd = allocFd(state);
        state.fds.set(fd, { fd, kind: 'random', flags, readable: true, writable: false });
        return fd;
    }
    /* 合成 procfs：命中就整条链路都走虚拟树，绝不再落到宿主 fs 上。 */
    const proc = procfsResolve(state, dirfd, guestPath);
    if (proc) {
        if (proc.err) return proc.err;
        return openProcfs(state, proc, flags);
    }
    const resolved = resolveGuestPath(state, dirfd, guestPath);
    if (resolved.err) return resolved.err;
    const access = flags & O_ACCMODE;
    const wantWrite = access === O_WRONLY || access === O_RDWR;
    let st = null;
    try {
        st = fs.statSync(resolved.host);
    } catch {
        st = null;
    }
    if (st && (flags & O_EXCL) && (flags & O_CREAT)) return -E.EXIST;
    if (!st) {
        if (!(flags & O_CREAT)) return -E.NOENT;
        if (!wantWrite) return -E.NOENT;
        try {
            fs.mkdirSync(nodePath.dirname(resolved.host), { recursive: true });
            fs.writeFileSync(resolved.host, Buffer.alloc(0));
            st = fs.statSync(resolved.host);
        } catch (error) {
            return hostErrno(error);
        }
    }
    if (st.isDirectory()) {
        if ((flags & O_ACCMODE) === O_WRONLY || (flags & O_ACCMODE) === O_RDWR) return -E.ISDIR;
        let names;
        try {
            names = fs.readdirSync(resolved.host, { withFileTypes: true });
        } catch (error) {
            return hostErrno(error);
        }
        const dirents = [{ name: '.', type: 4 }, { name: '..', type: 4 }];
        for (const dirent of names) {
            const type = dirent.isDirectory() ? 4 : dirent.isSymbolicLink() ? 10 : dirent.isFile() ? 8 : 0;
            dirents.push({ name: dirent.name, type });
        }
        const fd = allocFd(state);
        /* 目录 fd 和普通文件 fd 一样把读位置放在共享的 `shared.pos` 上：
         * getdents64 按它切条目，lseek(8) 重置它，rewinddir(3) 因此能用。 */
        state.fds.set(fd, {
            fd,
            kind: 'dir',
            hostPath: resolved.host,
            dirents,
            shared: { pos: 0 },
            flags,
            readable: true,
            writable: false,
        });
        return fd;
    }
    let data;
    try {
        if ((flags & O_TRUNC) && wantWrite) data = Buffer.alloc(0);
        else if (st.size > 0) data = fs.readFileSync(resolved.host);
        else data = Buffer.alloc(0);
    } catch (error) {
        return hostErrno(error);
    }
    const entry = {
        fd: 0,
        kind: 'file',
        hostPath: resolved.host,
        data,
        size: (flags & O_TRUNC) && wantWrite ? 0 : data.length,
        shared: { pos: flags & O_APPEND ? data.length : 0 },
        flags,
        readable: access === O_RDONLY || access === O_RDWR,
        writable: wantWrite,
    };
    const fd = allocFd(state);
    entry.fd = fd;
    state.fds.set(fd, entry);
    return fd;
}

/* 217 getdents64(unsigned int fd, struct linux_dirent64 *dirp, unsigned int count)
 *
 * 返回写入的字节数（0 = 目录读完），失败 -errno。
 *
 * 游标就是 `entry.shared.pos`（和 lseek(8) 共用），每条记录按内核的
 * linux_dirent64 布局：d_ino(8) d_off(8) d_reclen(2) d_type(1) d_name+NUL，
 * reclen 按 8 字节对齐。缓冲区连一条都放不下时按内核口径给 -EINVAL，
 * 而不是返回 0（返回 0 会被调用方当成"目录结束"，静默丢条目）。
 */
function sysGetdents64(state, p) {
    const mem = memOf(state);
    const fd = asI32(p[0]);
    const dirp = asU32(p[1]);
    const count = asU32(p[2]);
    const entry = state.fds.get(fd);
    if (!entry) return -E.BADF;
    if (entry.kind !== 'dir') return -E.NOTDIR;
    let written = 0;
    while (entry.shared.pos < entry.dirents.length) {
        const pos = entry.shared.pos;
        const dirent = entry.dirents[pos];
        const nameBytes = Buffer.from(dirent.name, 'utf8');
        const recordLen = alignUp(19 + nameBytes.length + 1, 8);
        if (written + recordLen > count) {
            if (written === 0) return -E.INVAL;
            break;
        }
        const record = Buffer.alloc(recordLen);
        record.writeBigUInt64LE(BigInt(0x100 + pos), 0);
        record.writeBigInt64LE(BigInt(pos + 1), 8);
        record.writeUInt16LE(recordLen, 16);
        record.writeUInt8(dirent.type, 18);
        nameBytes.copy(record, 19);
        writeBytes(mem, dirp + written, record);
        written += recordLen;
        entry.shared.pos = pos + 1;
    }
    return written;
}

/* ------------------------------------------------ 路径/元数据 syscall 组
 *
 * rt.c6（c6c 自带运行时，每个 TU 都会被 include）点的是**老号**：
 * unlink 87 / rename 82 / rmdir 84 / chmod 90 / lstat 6 / mkdir 83 /
 * chdir 80 / readlink 89；直接用 `syscall()` 的代码走 *at 形态
 * （258/263/264/267/268/269）。两套共用一个 helper，语义必须一致：
 *   非负成功（*at 系是 0），失败 -errno。
 * 全部落在宿主的 root 沙箱里（resolveGuestPath 会拒绝逃出 root 的路径）。
 */

/** 解析 (dirfd, guest 路径指针) → `{ host }` 或 `{ err }`，*at 系共用。 */
function resolveAt(state, dirfd, pathPtr) {
    const guestPath = readCString(memOf(state), pathPtr);
    if (guestPath === '') return { err: -E.NOENT };   /* 空路径只有带 AT_EMPTY_PATH 的才有意义 */
    /* 合成 /proc 是只读虚拟树：改操作（mkdir/unlink/rename/chmod…）一律不能
     * 掉到真实 fs 上，按内核口径给 -EPERM。专门支持的 open/stat/readlink/
     * access 在各自的 syscall 里先一步处理掉了。 */
    if (procfsResolve(state, dirfd, guestPath)) return { err: -E.PERM };
    return resolveGuestPath(state, dirfd, guestPath);
}

/* 258 mkdirat(int dirfd, const char *path, mode_t mode) / 83 mkdir(path, mode) */
function mkdirAt(state, dirfd, pathPtr, mode) {
    const resolved = resolveAt(state, dirfd, pathPtr);
    if (resolved.err) return resolved.err;
    try {
        fs.mkdirSync(resolved.host, { mode: mode & 0o7777 });
    } catch (error) {
        return hostErrno(error);
    }
    return 0;
}

function sysMkdirat(state, p) {
    return mkdirAt(state, asI32(p[0]), asU32(p[1]), asI32(p[2]));
}

function sysMkdir(state, p) {
    return mkdirAt(state, AT_FDCWD, asU32(p[0]), asI32(p[1]));
}

/* 263 unlinkat(int dirfd, const char *path, int flags)
 * 87 unlink(path) == unlinkat(AT_FDCWD, path, 0)
 * 84 rmdir(path)  == unlinkat(AT_FDCWD, path, AT_REMOVEDIR) */
function unlinkAt(state, dirfd, pathPtr, flags) {
    const resolved = resolveAt(state, dirfd, pathPtr);
    if (resolved.err) return resolved.err;
    try {
        if (flags & AT_REMOVEDIR) fs.rmdirSync(resolved.host);
        else fs.unlinkSync(resolved.host);
    } catch (error) {
        return hostErrno(error);
    }
    return 0;
}

function sysUnlinkat(state, p) {
    return unlinkAt(state, asI32(p[0]), asU32(p[1]), asI32(p[2]));
}

function sysUnlink(state, p) {
    return unlinkAt(state, AT_FDCWD, asU32(p[0]), 0);
}

function sysRmdir(state, p) {
    return unlinkAt(state, AT_FDCWD, asU32(p[0]), AT_REMOVEDIR);
}

/* 264 renameat(int olddirfd, const char *old, int newdirfd, const char *new)
 * 82 rename(old, new) == renameat(AT_FDCWD, old, AT_FDCWD, new) */
function renameAt(state, oldDirfd, oldPtr, newDirfd, newPtr) {
    const from = resolveAt(state, oldDirfd, oldPtr);
    if (from.err) return from.err;
    const to = resolveAt(state, newDirfd, newPtr);
    if (to.err) return to.err;
    try {
        fs.renameSync(from.host, to.host);
    } catch (error) {
        return hostErrno(error);
    }
    return 0;
}

function sysRenameat(state, p) {
    return renameAt(state, asI32(p[0]), asU32(p[1]), asI32(p[2]), asU32(p[3]));
}

function sysRename(state, p) {
    return renameAt(state, AT_FDCWD, asU32(p[0]), AT_FDCWD, asU32(p[1]));
}

/* 90 chmod(path, mode) / 268 fchmodat(dirfd, path, mode) —— x86-64 的
 * fchmodat 只有 3 个参数（flags 由 glibc 自己模拟），这里按裸调用收 3 个。 */
function chmodAt(state, dirfd, pathPtr, mode) {
    const resolved = resolveAt(state, dirfd, pathPtr);
    if (resolved.err) return resolved.err;
    try {
        fs.chmodSync(resolved.host, mode & 0o7777);
    } catch (error) {
        return hostErrno(error);
    }
    return 0;
}

function sysChmod(state, p) {
    return chmodAt(state, AT_FDCWD, asU32(p[0]), asI32(p[1]));
}

function sysFchmodat(state, p) {
    return chmodAt(state, asI32(p[0]), asU32(p[1]), asI32(p[2]));
}

/* 91 fchmod(int fd, mode_t mode)：普通文件/目录真改权限；终端（stdin/out/err）
 * 改权限是空操作但合法；管道没有权限位，按内核口径给 -EINVAL。 */
function sysFchmod(state, p) {
    const entry = state.fds.get(asI32(p[0]));
    if (!entry) return -E.BADF;
    const mode = asI32(p[1]) & 0o7777;
    if (entry.procfs) return -E.PERM;   /* /proc 下的条目改不了权限 */
    if (entry.kind === 'file' || entry.kind === 'dir') {
        try {
            fs.chmodSync(entry.hostPath, mode);
        } catch (error) {
            return hostErrno(error);
        }
        return 0;
    }
    if (entry.kind === 'stdin' || entry.kind === 'stdout' || entry.kind === 'stderr') return 0;
    return -E.INVAL;
}

/* 267 readlinkat(int dirfd, const char *path, char *buf, size_t bufsiz)
 * 89 readlink(path, buf, bufsiz) == readlinkat(AT_FDCWD, path, buf, bufsiz)
 * 返回读到的字节数（**不写 NUL**，缓冲区不够就截断，和内核一样），
 * 目标不是符号链接时 -EINVAL。 */
function readlinkAt(state, dirfd, pathPtr, bufPtr, size) {
    const mem = memOf(state);
    /* 合成 /proc 里的符号链接：/proc/self/exe 与 /proc/self/fd/<n>。 */
    const proc = procfsResolve(state, dirfd, readCString(mem, pathPtr));
    if (proc) {
        if (proc.err) return proc.err;
        const linkTarget = procfsLinkTarget(state, proc.path);
        if (linkTarget === null) return -E.INVAL;   /* 不是符号链接，和内核一样 */
        const linkBytes = Buffer.from(linkTarget, 'utf8');
        const linkCount = Math.min(linkBytes.length, size);
        if (linkCount > 0) writeBytes(mem, bufPtr, linkBytes.subarray(0, linkCount));
        return linkCount;
    }
    const resolved = resolveAt(state, dirfd, pathPtr);
    if (resolved.err) return resolved.err;
    let target;
    try {
        target = fs.readlinkSync(resolved.host);
    } catch (error) {
        return hostErrno(error);
    }
    const bytes = Buffer.from(target, 'utf8');
    const n = Math.min(bytes.length, size);
    if (n > 0) writeBytes(mem, bufPtr, bytes.subarray(0, n));
    return n;
}

function sysReadlinkat(state, p) {
    return readlinkAt(state, asI32(p[0]), asU32(p[1]), asU32(p[2]), asU32(p[3]));
}

function sysReadlink(state, p) {
    return readlinkAt(state, AT_FDCWD, asU32(p[0]), asU32(p[1]), asU32(p[2]));
}

/* 80 chdir(const char *path)：只改宿主的解析基点，不 chdir 宿主进程自己。
 * guestCwd（getcwd(79) 报的字符串）和 cwdHost（相对路径的解析基点）一起更新；
 * 两者都由 resolveGuestPath 的 root 检查约束，所以 chdir 出去也没法破沙箱。 */
function sysChdir(state, p) {
    const guestPath = readCString(memOf(state), asU32(p[0]));
    /* chdir 进合成 /proc：cwdHost 置 null 表示"cwd 是虚拟的"，之后任何相对
     * 路径都只可能在 /proc 里（procfsBase 用 guestCwd 当基点）。 */
    const proc = procfsResolve(state, AT_FDCWD, guestPath);
    if (proc) {
        if (proc.err) return proc.err;
        if (proc.kind !== 'dir') return -E.NOTDIR;
        state.guestCwd = proc.path;
        state.cwdHost = null;
        return 0;
    }
    const resolved = resolveGuestPath(state, AT_FDCWD, guestPath);
    if (resolved.err) return resolved.err;
    let st;
    try {
        st = fs.statSync(resolved.host);
    } catch (error) {
        return hostErrno(error);
    }
    if (!st.isDirectory()) return -E.NOTDIR;
    state.cwdHost = resolved.host;
    state.guestCwd = nodePath.posix.normalize(
        guestPath.startsWith('/') ? guestPath : nodePath.posix.join(state.guestCwd, guestPath)
    );
    return 0;
}

/* 74 fsync(int fd) / 75 fdatasync(int fd)：宿主文件层是"每次 write 立刻把整个
 * 文件回写到宿主"（见 sysWrite），到 fsync 时数据已经在盘上，所以对普通文件
 * 和目录**诚实地**返回 0；管道/终端不是文件，按内核口径给 -EINVAL。 */
function sysFsync(state, p) {
    const entry = state.fds.get(asI32(p[0]));
    if (!entry) return -E.BADF;
    if (entry.kind === 'file' || entry.kind === 'dir') return 0;
    return -E.INVAL;
}

/* 77 ftruncate(int fd, off_t len)：真截断（加长补 0），并回写宿主文件。
 * 返回 0 或 -errno；目录 -EISDIR，管道/终端 -EINVAL。 */
function sysFtruncate(state, p) {
    const entry = state.fds.get(asI32(p[0]));
    const len = asI64(p[1]);
    if (!entry) return -E.BADF;
    if (entry.kind !== 'file') return entry.kind === 'dir' ? -E.ISDIR : -E.INVAL;
    /* 合成 /proc 文件是"打开时的快照"，截断没有意义（内核也给它 EINVAL）。 */
    if (entry.virtual) return -E.INVAL;
    if (len < 0n || len > 0x7fffffffn) return -E.INVAL;
    const size = Number(len);
    const data = Buffer.alloc(size);
    entry.data.copy(data, 0, 0, Math.min(size, entry.data.length));
    entry.data = data;
    entry.size = size;
    if (entry.shared.pos > size) entry.shared.pos = size;
    try {
        fs.writeFileSync(entry.hostPath, data);
    } catch (error) {
        return hostErrno(error);
    }
    return 0;
}

/* 19 readv(int fd, const struct iovec *iov, int iovcnt)
 * 20 writev(int fd, const struct iovec *iov, int iovcnt)
 * iovec 是 `{ u64 base; u64 len; }`（16 字节）。逐段走同一个 fd 的
 * read/write 实现（共享读位置），短读/短写就停，返回总字节数或 -errno。 */
function iovecList(state, iovPtr, iovCnt) {
    const mem = memOf(state);
    if (iovCnt < 0 || iovCnt > 1024) return { err: -E.INVAL };
    const list = [];
    for (let i = 0; i < iovCnt; i++) {
        const base = iovPtr + i * 16;
        list.push({ off: asU32(readU64(mem, base)), len: asU32(readU64(mem, base + 8)) });
    }
    return { list };
}

function sysReadv(state, p) {
    const fd = asI32(p[0]);
    const iovs = iovecList(state, asU32(p[1]), asI32(p[2]));
    if (iovs.err) return iovs.err;
    let total = 0;
    for (const iov of iovs.list) {
        if (iov.len === 0) continue;
        const n = sysRead(state, [BigInt(fd), BigInt(iov.off), BigInt(iov.len)]);
        if (n < 0) return total > 0 ? total : n;
        total += n;
        if (n < iov.len) break;
    }
    return total;
}

function sysWritev(state, p) {
    const fd = asI32(p[0]);
    const iovs = iovecList(state, asU32(p[1]), asI32(p[2]));
    if (iovs.err) return iovs.err;
    let total = 0;
    for (const iov of iovs.list) {
        if (iov.len === 0) continue;
        const n = sysWrite(state, [BigInt(fd), BigInt(iov.off), BigInt(iov.len)]);
        if (n < 0) return total > 0 ? total : n;
        total += n;
        if (n < iov.len) break;
    }
    return total;
}

/* 269 faccessat(int dirfd, const char *path, int mode, int flags)
 * mode 就是 R_OK(4)/W_OK(2)/X_OK(1)/F_OK(0)，和 node 的 fs.constants 相同。
 * AT_SYMLINK_NOFOLLOW 时悬空符号链接也算"存在"（内核口径）。 */
function sysFaccessat(state, p) {
    const mode = asI32(p[2]) & 0x7;
    const flags = asI32(p[3]);
    /* 合成 /proc：按合成的权限位判定（文件 0444/0400、目录 0555），这样
     * X_OK 对非可执行的 /proc 文件才是 EACCES。 */
    const proc = procfsResolve(state, asI32(p[0]), readCString(memOf(state), asU32(p[1])));
    if (proc) {
        if (proc.err) return proc.err;
        const info = procfsStatInfo(state, proc.path, !(flags & AT_SYMLINK_NOFOLLOW));
        if (!info) return -E.NOENT;
        if ((mode & 0x2) && !(info.mode & 0o222)) return -E.ACCES;   /* W_OK */
        if ((mode & 0x4) && !(info.mode & 0o444)) return -E.ACCES;   /* R_OK */
        if ((mode & 0x1) && !(info.mode & 0o111)) return -E.ACCES;   /* X_OK */
        return 0;                                                    /* F_OK */
    }
    const resolved = resolveAt(state, asI32(p[0]), asU32(p[1]));
    if (resolved.err) return resolved.err;
    try {
        if (flags & AT_SYMLINK_NOFOLLOW) {
            const st = fs.lstatSync(resolved.host);
            if (st.isSymbolicLink()) return 0;
        }
        fs.accessSync(resolved.host, mode);
    } catch (error) {
        return hostErrno(error);
    }
    return 0;
}

/* 332 statx(int dirfd, const char *path, int flags, unsigned mask,
 *           struct statx *buf)
 * 填 STATX_BASIC_STATS（见 writeStatx），返回 0 或 -errno。
 * 空路径只在带 AT_EMPTY_PATH 时合法（等价 fstat(dirfd)）。 */
function sysStatx(state, p) {
    const dirfd = asI32(p[0]);
    const pathPtr = asU32(p[1]);
    const flags = asI32(p[2]);
    const statxPtr = asU32(p[4]);
    const guestPath = readCString(memOf(state), pathPtr);
    let info;
    if (guestPath === '') {
        if (!(flags & AT_EMPTY_PATH)) return -E.NOENT;
        const entry = state.fds.get(dirfd);
        if (!entry) return -E.BADF;
        if (entry.procfs) {
            info = procfsStatInfo(state, entry.procPath, true);
            if (!info) return -E.NOENT;
        } else {
            try {
                info = hostStatInfo(fs.statSync(entry.hostPath || '.'));
            } catch {
                info = { mode: 0o100644, size: entry.data ? entry.data.length : 0 };
            }
        }
    } else {
        const proc = procfsResolve(state, dirfd, guestPath);
        if (proc) {
            if (proc.err) return proc.err;
            info = procfsStatInfo(state, proc.path, !(flags & AT_SYMLINK_NOFOLLOW));
            if (!info) return -E.NOENT;
        } else {
            const resolved = resolveGuestPath(state, dirfd, guestPath);
            if (resolved.err) return resolved.err;
            try {
                info = hostStatInfo(
                    flags & AT_SYMLINK_NOFOLLOW ? fs.lstatSync(resolved.host) : fs.statSync(resolved.host)
                );
            } catch (error) {
                return hostErrno(error);
            }
        }
    }
    writeStatx(state, statxPtr, info);
    return 0;
}

/* 318 getrandom(void *buf, size_t buflen, unsigned int flags)
 * 用 node 的密码学随机源（crypto.randomFillSync）。GRND_NONBLOCK /
 * GRND_RANDOM / GRND_INSECURE 只影响"会不会阻塞"，宿主从不阻塞，全部忽略。
 * 返回写入的字节数；buflen == 0 返回 0；buf 越界 -EFAULT。 */
function sysGetrandom(state, p) {
    const mem = memOf(state);
    const ptr = asU32(p[0]);
    const len = asU32(p[1]);
    if (len === 0) return 0;
    if (len > 0x7ffffff0) return -E.INVAL;
    writeBytes(mem, ptr, crypto.randomFillSync(Buffer.alloc(len)));
    return len;
}

/* 63 uname(struct utsname *)：6 个 65 字节的定长字段（390 字节）。
 * guest 只看字符串内容，宿主的真实 nodename 与内核版本跟 native 那边一致
 * 没意义（同一台机器上 native 拿到的是真的），所以这里给稳定的 wasm 标识。 */
function sysUname(state, p) {
    const mem = memOf(state);
    const buf = Buffer.alloc(65 * 6);
    ['Linux', 'c6wasm', '6.0.0-c6wasm', '#1 wasm32 smp', 'x86_64', '(none)'].forEach((text, i) => {
        buf.write(text, i * 65, 'utf8');
    });
    writeBytes(mem, asU32(p[0]), buf);
    return 0;
}

/* 98 getrusage(int who, struct rusage *usage)：144 字节 = 2 × timeval +
 * 14 × long。只填 utime/stime（node 报的进程 CPU 时间），其余计数器保持 0——
 * 宿主没有内核计数器，编造数字比留 0 更糟。返回 0 或 -EFAULT。 */
function sysGetrusage(state, p) {
    const mem = memOf(state);
    const ptr = asU32(p[1]);
    if (ptr === 0) return -E.FAULT;
    const usage = process.cpuUsage();
    const buf = Buffer.alloc(144);
    buf.writeBigInt64LE(BigInt(Math.floor(usage.user / 1e6)), 0);
    buf.writeBigInt64LE(BigInt((usage.user % 1e6) * 1000), 8);
    buf.writeBigInt64LE(BigInt(Math.floor(usage.system / 1e6)), 16);
    buf.writeBigInt64LE(BigInt((usage.system % 1e6) * 1000), 24);
    writeBytes(mem, ptr, buf);
    return 0;
}

/* 102 getuid / 107 geteuid：报宿主进程的真实 uid（std 的测试按"是不是 0"分支）。 */
function sysGetuid(state, p) {
    void state;
    void p;
    return hostUid();
}

/* 24 sched_yield()：单线程宿主没有可让出的线程，恒成功（内核上它也只是提示）。 */
function sysSchedYield(state, p) {
    void state;
    void p;
    return 0;
}

/* 201 time(time_t *tloc)：秒级墙钟，tloc 非空时同时写回；返回秒数。 */
function sysTime(state, p) {
    const ptr = asU32(p[0]);
    const sec = BigInt(Math.floor(Date.now() / 1000));
    if (ptr !== 0) writeI64(memOf(state), ptr, sec);
    return sec;
}

/* 41 socket：宿主没有 socket 层（AF_INET/AF_UNIX 的绑定、监听、连接都要事件
 * 循环和内核网络栈），所以明确 -ENOSYS，绝不假装成功。 */
function sysSocket(state, p) {
    void state;
    void p;
    return -E.NOSYS;
}

/* 53 socketpair（x86-64 是 53；199 不是 x86-64 的号）。同理：没有 socket
 * 层，用内存管道冒充 AF_UNIX 流会让 std/net 走错分支，明确 -ENOSYS。 */
function sysSocketpair(state, p) {
    void state;
    void p;
    return -E.NOSYS;
}

/* -------------------------------------------------- 明确不做（-ENOSYS）的号
 *
 * 单线程 node 宿主没有这些机制的底层，下面每个号都保持默认的 -ENOSYS，
 * 理由记在这里（同时在 makeSyscall 里被记进 state.unimplementedSyscalls，
 * `run-c6wasm.mjs -v` 会打出来，方便对拍时确认"是缺口"还是"算错了"）：
 *
 *   13  rt_sigaction     没有信号机制（连 kill(62) 都是直接 exit）
 *   41  socket           没有内核网络栈（见 sysSocket）
 *   53  socketpair       没有 socket 层（见 sysSocketpair）
 *   57  fork             没有进程模型；clone(56)/clone3(435) 同理
 *   59  execve           同上
 *   61  wait4            同上
 *   202 futex            单线程宿主，FUTEX_WAIT 无法阻塞也不会被唤醒
 *   232 epoll_wait       没有 epoll（reactor/executor 这一类要事件循环）
 *   233 epoll_ctl        同上；291 epoll_create1 同理
 *   99  sysinfo          结构体按内核版本变，宿主没有对应数据源
 */
export const UNIMPLEMENTED_SYSCALLS = Object.freeze({
    13: 'rt_sigaction: no signal machinery in the host',
    41: 'socket: no kernel network stack',
    53: 'socketpair: no socket layer at all',
    57: 'fork: no process model',
    59: 'execve: no process model',
    61: 'wait4: no process model',
    99: 'sysinfo: no kernel data source',
    202: 'futex: single-threaded, wait can never be satisfied',
    232: 'epoll_wait: no epoll in the host',
    233: 'epoll_ctl: no epoll in the host',
    291: 'epoll_create1: no epoll in the host',
});

const SYSCALLS = new Map([
    [0, sysRead],
    [1, sysWrite],
    [3, sysClose],
    [4, sysStat],
    [5, sysFstat],
    [6, sysLstat],
    [7, sysPoll],
    [8, sysLseek],
    [9, sysMmap],
    [11, sysMunmap],
    [12, sysBrk],
    [16, sysIoctl],
    [19, sysReadv],
    [20, sysWritev],
    [22, sysPipe],
    [24, sysSchedYield],
    [32, sysDup],
    [33, sysDup2],
    [35, sysNanosleep],
    [39, sysGetpid],
    [41, sysSocket],
    [53, sysSocketpair],
    [60, sysExit],
    [62, sysKill],
    [63, sysUname],
    [72, sysFcntl],
    [74, sysFsync],
    [75, sysFsync],
    [77, sysFtruncate],
    [79, sysGetcwd],
    [80, sysChdir],
    [82, sysRename],
    [83, sysMkdir],
    [84, sysRmdir],
    [87, sysUnlink],
    [89, sysReadlink],
    [90, sysChmod],
    [91, sysFchmod],
    [96, sysGettimeofday],
    [98, sysGetrusage],
    [102, sysGetuid],
    [107, sysGetuid],
    [158, sysArchPrctl],
    [160, sysSetrlimit],
    [186, sysGettid],
    [201, sysTime],
    [217, sysGetdents64],
    [218, sysSetTidAddress],
    [228, sysClockGettime],
    [231, sysExitGroup],
    [257, sysOpenat],
    [258, sysMkdirat],
    [262, sysNewfstatat],
    [263, sysUnlinkat],
    [264, sysRenameat],
    [267, sysReadlinkat],
    [268, sysFchmodat],
    [269, sysFaccessat],
    [302, sysPrlimit64],
    [318, sysGetrandom],
    [332, sysStatx],
]);

/** Syscall numbers the local host has real (non -ENOSYS) semantics for. */
export const IMPLEMENTED_SYSCALLS = Object.freeze([...SYSCALLS.keys()].sort((a, b) => a - b));

/* --------------------------------------------------------- import plumbing */

function makeSyscall(state) {
    const signature = state.syscallSignature;
    const resultType = signature && signature.results.length ? signature.results[0] : 'i64';

    return function syscall(...rawArgs) {
        state.syscalls++;
        const nr = asI32(rawArgs[0]);
        const params = new Array(8).fill(0n);
        for (let i = 0; i < 8 && i + 1 < rawArgs.length; i++) params[i] = toBig(rawArgs[i + 1]);
        let value;
        try {
            const impl = SYSCALLS.get(nr);
            if (impl) {
                value = impl(state, params);
            } else {
                value = -E.NOSYS;
            }
        } catch (error) {
            if (error instanceof GuestFault) {
                value = -E.FAULT;
            } else {
                throw error;
            }
        }
        /* Record every number that ended up unimplemented, whether it is
         * entirely unknown or a listed-but-stubbed syscall such as socket(41). */
        const raw = typeof value === 'bigint' ? Number(value) : value;
        if (raw === -E.NOSYS) state.unimplementedSyscalls.add(nr);
        if (typeof value === 'bigint') {
            return resultType === 'i32' ? Number(value) : value;
        }
        const numeric = Number(value);
        if (!Number.isFinite(numeric)) {
            /* A host bug, not a guest problem: surface it instead of returning 0. */
            throw new TypeError(`linux.syscall(${nr}) returned a non-numeric value: ${String(value)}`);
        }
        if (resultType === 'i32') return Math.trunc(numeric) | 0;
        return BigInt(Math.trunc(numeric));
    };
}

function stubFor(importEntry) {
    const type = importEntry && importEntry.type;
    const results = type && type.results ? type.results : ['i64'];
    const result = results.length ? results[0] : 'void';
    if (result === 'void') return () => undefined;
    if (result === 'f32' || result === 'f64') return () => 0;
    const value = -E.NOSYS;
    if (result === 'i32') return () => value;
    return () => BigInt(value);
}

function createMemoryForImport(entry) {
    const limits = (entry && entry.limits) || { min: 256, max: 1024 };
    const descriptor = { initial: limits.min };
    if (limits.max !== null && limits.max !== undefined) descriptor.maximum = limits.max;
    if (limits.shared) descriptor.shared = true;
    return new WebAssembly.Memory(descriptor);
}

function createTableForImport(entry) {
    const limits = (entry && entry.limits) || { min: 1, max: null };
    const descriptor = { element: 'anyfunc', initial: Math.max(limits.min, 1) };
    if (limits.max !== null && limits.max !== undefined) descriptor.maximum = limits.max;
    return new WebAssembly.Table(descriptor);
}

function buildImports(module, parsed, state) {
    const imports = Object.create(null);
    const importList = WebAssembly.Module.imports(module);
    const details = parsed.imports || [];
    const detailFor = (imp) =>
        details.find((d) => d.module === imp.module && d.name === imp.name) || null;

    for (const imp of importList) {
        const bucket = (imports[imp.module] = imports[imp.module] || Object.create(null));
        const detail = detailFor(imp);
        if (imp.kind === 'function') {
            if (imp.module === 'linux' && imp.name === 'syscall') {
                bucket[imp.name] = makeSyscall(state);
            } else {
                state.unimplementedImports.push(`${imp.module}.${imp.name}`);
                bucket[imp.name] = stubFor(detail);
            }
        } else if (imp.kind === 'memory') {
            bucket[imp.name] = createMemoryForImport(detail);
        } else if (imp.kind === 'table') {
            bucket[imp.name] = createTableForImport(detail);
        } else {
            throw new WasmStructureError(
                `module imports ${imp.kind} '${imp.module}.${imp.name}', which the wasm-linux ABI does not define`
            );
        }
    }
    return imports;
}

/* --------------------------------------------------------------- heap base */

function resolveHeapBase(state, options) {
    if (state.heapBaseOption !== null && Number.isFinite(state.heapBaseOption)) {
        return alignUp(Math.max(0, Math.trunc(state.heapBaseOption)), 16);
    }
    const exported = state.exports ? state.exports.__heap_base : undefined;
    let declared = null;
    if (typeof exported === 'number') declared = exported;
    else if (typeof exported === 'bigint') declared = Number(exported);
    else if (exported && typeof exported.value === 'number') declared = exported.value;
    else if (exported && typeof exported.value === 'bigint') declared = Number(exported.value);
    else if (typeof exported === 'function') {
        try {
            declared = Number(exported());
        } catch {
            declared = null;
        }
    }
    if (declared !== null && Number.isFinite(declared) && declared > 0) return alignUp(declared, 16);
    /* No data-segment introspection through WebAssembly.Module: use the
     * documented convention (a quarter of the initial memory, never below the
     * 64 KiB null hole + DATA_BASE). */
    const initial = state.memory ? state.memory.buffer.byteLength : PAGE * 256;
    return alignUp(Math.max(DEFAULT_HEAP_BASE, Math.floor(initial / 4)), 16);
}

/* -------------------------------------------------------------- public API */

function normalizeExitCode(value) {
    if (typeof value === 'bigint') return Number(BigInt.asUintN(8, value));
    if (typeof value === 'number' && Number.isFinite(value)) return Number(BigInt.asUintN(8, BigInt(Math.trunc(value))));
    return 0;
}

/**
 * Load and run a c6os wasm-linux program module synchronously.
 *
 * options: {
 *   argv?: string[],                       host-side only (the ABI has no argv import)
 *   stdin?: Buffer|Uint8Array|string       sequential byte source for read(0)
 *   cwd?: string                           host directory guest paths resolve under
 *   root?: string                          confinement root (defaults to cwd)
 *   guestCwd?: string                      what getcwd(79) reports (default: cwd)
 *   env?: Record<string,string>            recorded only; no env import in the ABI
 *   heapBase?: number                      override the brk(12) start
 *   stdio?: { out, err }                   stream-like or function sinks
 * }
 *
 * returns { stdout: Buffer, stderr: Buffer, exitCode, exports, memory }.
 * Traps propagate; exit(60)/exit_group(231) are folded into exitCode.
 */
export function runWasm(modulePath, options = {}) {
    let bytes;
    try {
        bytes = readModuleBytes(modulePath);
    } catch (error) {
        throw new WasmStructureError(`cannot read module: ${(error && error.message) || error}`);
    }

    let module;
    try {
        module = new WebAssembly.Module(bytes);
    } catch (error) {
        throw new WasmStructureError(`module does not compile: ${(error && error.message) || error}`);
    }

    let parsed;
    try {
        parsed = parseWasmModule(bytes);
    } catch (error) {
        parsed = { imports: [], exports: [], types: [] };
    }

    const exportList = WebAssembly.Module.exports(module);
    const memoryExport = exportList.find((entry) => entry.kind === 'memory');
    if (!memoryExport) {
        throw new WasmStructureError(
            "module exports no 'memory'; the c6os wasm-linux owner module must export its linear memory"
        );
    }
    const startExport = exportList.find((entry) => entry.kind === 'function' && entry.name === '_start');
    if (!startExport) {
        throw new WasmStructureError(
            "module does not export '_start'; the c6os wasm-linux owner module needs `_start: () -> i64`"
        );
    }
    const startDetail = (parsed.exports || []).find((entry) => entry.kind === 'function' && entry.name === '_start');
    if (startDetail && startDetail.type) {
        const { params, results } = startDetail.type;
        if (params.length !== 0) {
            throw new WasmStructureError(`'_start' must take no parameters, got ${params.length}`);
        }
        if (results.length > 1 || (results.length === 1 && results[0] !== 'i64' && results[0] !== 'i32')) {
            throw new WasmStructureError(
                `'_start' must return a single exit code (i64), got (${results.join(', ') || 'void'})`
            );
        }
    }

    const state = createState(options);
    /* 合成 /proc/self/exe 指向被加载的模块本身，/proc/self/cmdline 用
     * options.argv（run-c6wasm.mjs 把模块路径放在 argv[0]）。 */
    state.modulePath = nodePath.resolve(modulePath);
    state.moduleSize = bytes.length;
    const syscallImport = (parsed.imports || []).find((entry) => entry.module === 'linux' && entry.name === 'syscall');
    state.syscallSignature = syscallImport ? syscallImport.type : null;

    const imports = buildImports(module, parsed, state);

    let instance;
    try {
        instance = new WebAssembly.Instance(module, imports);
    } catch (error) {
        if (error instanceof WebAssembly.RuntimeError) throw error;
        throw new WasmStructureError(`module cannot be instantiated: ${(error && error.message) || error}`);
    }

    state.instance = instance;
    state.exports = instance.exports;
    state.memory = instance.exports[memoryExport.name];
    if (!(state.memory instanceof WebAssembly.Memory)) {
        throw new WasmStructureError(`exported memory '${memoryExport.name}' is not a WebAssembly.Memory`);
    }
    memOf(state);

    state.heapBase = resolveHeapBase(state, options);
    state.heapEnd = state.heapBase;
    if (state.heapBase > state.memory.buffer.byteLength && !ensureMemory(state, state.heapBase)) {
        state.heapBase = state.memory.buffer.byteLength;
        state.heapEnd = state.heapBase;
    }

    let exitCode = 0;
    const start = instance.exports[startExport.name];
    try {
        exitCode = normalizeExitCode(start());
    } catch (error) {
        if (error instanceof GuestExit) exitCode = error.code;
        else throw error;
    }

    return {
        stdout: Buffer.concat(state.stdout),
        stderr: Buffer.concat(state.stderr),
        exitCode,
        exports: instance.exports,
        memory: state.memory,
        instance,
        unimplementedImports: state.unimplementedImports,
        unimplementedSyscalls: [...state.unimplementedSyscalls].sort((a, b) => a - b),
        syscalls: state.syscalls,
        heapBase: state.heapBase,
        heapEnd: state.heapEnd,
    };
}