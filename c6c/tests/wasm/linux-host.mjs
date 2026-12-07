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
        cwdHost: cwd,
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
            if (entry.kind === 'dir') baseHost = entry.hostPath;
            else if (entry.kind === 'file') baseHost = nodePath.dirname(entry.hostPath);
            else return { err: -E.BADF };
        }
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
    const resolved = resolveAt(state, asI32(p[0]), asU32(p[1]));
    if (resolved.err) return resolved.err;
    const mode = asI32(p[2]) & 0x7;
    const flags = asI32(p[3]);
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
        try {
            info = hostStatInfo(fs.statSync(entry.hostPath || '.'));
        } catch {
            info = { mode: 0o100644, size: entry.data ? entry.data.length : 0 };
        }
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
    return typeof process.getuid === 'function' ? process.getuid() : 1000;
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