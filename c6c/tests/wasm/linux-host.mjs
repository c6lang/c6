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
 * `-ENOSYS` (-38).
 *
 * Syscalls with real semantics here: 0 read, 1 write, 3 close, 12 brk,
 * 35 nanosleep, 60 exit, 228 clock_gettime, 231 exit_group, plus a small
 * host-fs-backed file layer (4/5/217/257/262/8/79/83) and in-memory pipes
 * (22/32/33/72/16/7). Everything else is -ENOSYS (see SYSCALLS table).
 */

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

const POLLIN = 0x1;
const POLLOUT = 0x4;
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
        guestCwd: options.guestCwd || '/',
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

function resolveGuestPath(state, dirfd, guestPath) {
    let baseHost;
    if (guestPath.startsWith('/')) {
        baseHost = state.root;
    } else if (dirfd === AT_FDCWD || dirfd === undefined) {
        baseHost = state.cwdHost;
    } else {
        const entry = state.fds.get(dirfd);
        if (!entry) return { err: -E.BADF };
        if (entry.kind === 'dir') baseHost = entry.hostPath;
        else if (entry.kind === 'file') baseHost = nodePath.dirname(entry.hostPath);
        else return { err: -E.BADF };
    }
    const relative = guestPath.replace(/^\/+/, '');
    const host = nodePath.resolve(baseHost, relative.length ? relative : '.');
    const relToRoot = nodePath.relative(state.root, host);
    if (relToRoot.startsWith('..') || nodePath.isAbsolute(relToRoot)) return { err: -E.ACCES };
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
    const isDir = st.isDirectory();
    const isLink = typeof st.isSymbolicLink === 'function' && st.isSymbolicLink();
    const isChar = st.isCharacterDevice();
    const base = isDir ? 0o040000 : isLink ? 0o120000 : isChar ? 0o020000 : 0o100000;
    return {
        mode: base | (st.mode & 0o7777),
        size: Number(st.size) || 0,
        ino: Number(st.ino) || 1,
        nlink: Number(st.nlink) || 1,
        rdev: 0,
        blksize: 4096,
    };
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

function sysPoll(state, p) {
    const mem = memOf(state);
    const fdsPtr = asU32(p[0]);
    const nfds = asI32(p[1]);
    if (nfds < 0) return -E.INVAL;
    for (let i = 0; i < nfds; i++) {
        const base = fdsPtr + i * 8;
        const fd = readI32(mem, base);
        const events = readU16(mem, base + 4);
        /* Single-threaded host: every live descriptor is immediately ready. */
        const revents = state.fds.has(fd) ? (events & POLLOUT) | POLLIN : POLLNVAL;
        writeU16(mem, base + 6, revents);
    }
    return nfds;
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

function sysLseek(state, p) {
    const fd = asI32(p[0]);
    const offset = asI64(p[1]);
    const whence = asI32(p[2]);
    const entry = state.fds.get(fd);
    if (!entry) return -E.BADF;
    if (entry.kind === 'pipe-read' || entry.kind === 'pipe-write') return -E.SPIPE;
    if (entry.kind === 'stdin' || entry.kind === 'stdout' || entry.kind === 'stderr') return -E.SPIPE;
    let base;
    if (whence === 0) base = 0;
    else if (whence === 1) base = entry.shared.pos;
    else if (whence === 2) base = entry.data.length;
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
        writeStat(state, statPtr, { mode: 0o040755, size: 4096 });
        return 0;
    }
    if (entry.kind === 'pipe-read' || entry.kind === 'pipe-write') {
        writeStat(state, statPtr, { mode: 0o010600, size: 0 });
        return 0;
    }
    writeStat(state, statPtr, { mode: 0o020666, size: 0 });
    return 0;
}

function statAt(state, dirfd, pathPtr, statPtr, flags) {
    const mem = memOf(state);
    const AT_EMPTY_PATH = 0x1000;
    const guestPath = readCString(mem, pathPtr);
    if (guestPath === '' && (flags & AT_EMPTY_PATH)) return sysFstat(state, [dirfd, statPtr]);
    const resolved = resolveGuestPath(state, dirfd, guestPath);
    if (resolved.err) return resolved.err;
    let st;
    try {
        st = fs.statSync(resolved.host);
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

function sysNewfstatat(state, p) {
    return statAt(state, asI32(p[0]), asU32(p[1]), asU32(p[2]), asI32(p[3]));
}

function sysOpenat(state, p) {
    const mem = memOf(state);
    const dirfd = asI32(p[0]);
    const pathPtr = asU32(p[1]);
    const flags = asI32(p[2]);
    const guestPath = readCString(mem, pathPtr);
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
        state.fds.set(fd, { fd, kind: 'dir', hostPath: resolved.host, dirents, pos: 0, flags });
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

function sysGetdents64(state, p) {
    const mem = memOf(state);
    const fd = asI32(p[0]);
    const dirp = asU32(p[1]);
    const count = asU32(p[2]);
    const entry = state.fds.get(fd);
    if (!entry) return -E.BADF;
    if (entry.kind !== 'dir') return -E.NOTDIR;
    let written = 0;
    while (entry.pos < entry.dirents.length) {
        const dirent = entry.dirents[entry.pos];
        const nameBytes = Buffer.from(dirent.name, 'utf8');
        const recordLen = alignUp(19 + nameBytes.length + 1, 8);
        if (written + recordLen > count) break;
        const record = Buffer.alloc(recordLen);
        record.writeBigUInt64LE(BigInt(0x100 + entry.pos), 0);
        record.writeBigInt64LE(BigInt(entry.pos + 1), 8);
        record.writeUInt16LE(recordLen, 16);
        record.writeUInt8(dirent.type, 18);
        nameBytes.copy(record, 19);
        writeBytes(mem, dirp + written, record);
        written += recordLen;
        entry.pos++;
    }
    return written;
}

function sysMkdir(state, p) {
    const mem = memOf(state);
    const pathPtr = asU32(p[0]);
    const guestPath = readCString(mem, pathPtr);
    const resolved = resolveGuestPath(state, AT_FDCWD, guestPath);
    if (resolved.err) return resolved.err;
    try {
        fs.mkdirSync(resolved.host);
    } catch (error) {
        return hostErrno(error);
    }
    return 0;
}

function sysSocket(state, p) {
    void state;
    void p;
    /* No socket layer in the local acceptance host. */
    return -E.NOSYS;
}

const SYSCALLS = new Map([
    [0, sysRead],
    [1, sysWrite],
    [3, sysClose],
    [4, sysStat],
    [5, sysFstat],
    [7, sysPoll],
    [8, sysLseek],
    [9, sysMmap],
    [11, sysMunmap],
    [12, sysBrk],
    [16, sysIoctl],
    [22, sysPipe],
    [32, sysDup],
    [33, sysDup2],
    [35, sysNanosleep],
    [39, sysGetpid],
    [41, sysSocket],
    [60, sysExit],
    [62, sysKill],
    [72, sysFcntl],
    [79, sysGetcwd],
    [83, sysMkdir],
    [96, sysGettimeofday],
    [158, sysArchPrctl],
    [160, sysSetrlimit],
    [186, sysGettid],
    [217, sysGetdents64],
    [218, sysSetTidAddress],
    [228, sysClockGettime],
    [231, sysExitGroup],
    [257, sysOpenat],
    [262, sysNewfstatat],
    [302, sysPrlimit64],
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
 *   guestCwd?: string                      what getcwd(79) reports (default '/')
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