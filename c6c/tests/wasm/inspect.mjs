#!/usr/bin/env node
/**
 * inspect.mjs -- assert the structural contract of a c6os `.c6wasm` program module.
 *
 *   node c6c/tests/wasm/inspect.mjs <app.c6wasm> [--min-pages N] [--json]
 *
 * Contract (docs/design/c6-wasm-direct-backend.md §1 / §3.2):
 *   * the binary passes `WebAssembly.validate`;
 *   * the import set is exactly ["linux.syscall"] (nothing else is emitted);
 *   * exports include `_start` (() -> i64), `memory` and
 *     `__indirect_function_table` (extra exports such as `__heap_base` are fine);
 *   * the exported linear memory has at least --min-pages initial pages
 *     (default 256 = 16 MiB, the documented initial size).
 *
 * Exit codes: 0 contract holds, 1 contract violation, 2 usage error.
 * Used by c6c/tests/wasmcheck.sh, but also runs standalone.
 */

import fs from 'node:fs';
import process from 'node:process';
import { inspect } from './linux-host.mjs';

const REQUIRED_IMPORTS = ['linux.syscall'];
const REQUIRED_EXPORTS = ['_start', 'memory', '__indirect_function_table'];
const DEFAULT_MIN_PAGES = 256;
const PAGE_BYTES = 65536;

class ContractError extends Error {}

function fail(message) {
    throw new ContractError(message);
}

function readU32(bytes, cursor) {
    let result = 0;
    let shift = 0;
    for (;;) {
        if (cursor.pos >= bytes.length) fail('truncated LEB128');
        const byte = bytes[cursor.pos++];
        result |= (byte & 0x7f) << shift;
        if ((byte & 0x80) === 0) return result >>> 0;
        shift += 7;
        if (shift > 35) fail('LEB128 too long');
    }
}

/**
 * Minimal section walk: we only need the memory limits (section 5). Everything
 * else is checked through the real WebAssembly API, which is the authority.
 */
function readMemoryPages(bytes) {
    if (bytes.length < 8 || bytes[0] !== 0x00 || bytes[1] !== 0x61 ||
            bytes[2] !== 0x73 || bytes[3] !== 0x6d) {
        fail('not a wasm binary (bad magic)');
    }
    if (bytes[4] !== 0x01 || bytes[5] !== 0x00 || bytes[6] !== 0x00 || bytes[7] !== 0x00) {
        fail('unsupported wasm version');
    }
    const cursor = { pos: 8 };
    let pages = null;
    while (cursor.pos < bytes.length) {
        const id = bytes[cursor.pos++];
        const size = readU32(bytes, cursor);
        const end = cursor.pos + size;
        if (end > bytes.length) fail('truncated section payload');
        if (id === 5) {
            const count = readU32(bytes, cursor);
            if (count < 1) fail('memory section declares no memory');
            if (pages !== null) fail('module declares more than one memory section');
            for (let i = 0; i < count; i++) {
                const flags = readU32(bytes, cursor);
                const min = readU32(bytes, cursor);
                if (flags & 0x01) readU32(bytes, cursor); /* max */
                if (pages === null || min > pages) pages = min;
            }
        }
        cursor.pos = end;
    }
    if (pages === null) fail('module has no memory section');
    return pages;
}

function checkModule(modulePath, minPages) {
    const report = inspect(modulePath);
    if (report.error) fail(report.error);
    if (!report.valid) fail('WebAssembly.validate rejected the module');

    const imports = [...report.imports].sort();
    const expected = [...REQUIRED_IMPORTS].sort();
    if (imports.length !== expected.length || imports.some((name, i) => name !== expected[i])) {
        fail(`imports must be exactly ${JSON.stringify(REQUIRED_IMPORTS)}, got ${JSON.stringify(report.imports)}`);
    }

    const exportNames = new Set(report.exports);
    for (const name of REQUIRED_EXPORTS) {
        if (!exportNames.has(name)) fail(`missing export '${name}' (got ${JSON.stringify(report.exports)})`);
    }

    const start = (report.exportDetails || []).find((entry) => entry.name === '_start');
    if (!start || start.kind !== 'function' || !start.type) {
        fail("export '_start' is not a function");
    }
    if (start.type.params.length !== 0) {
        fail(`'_start' must take no parameters, got ${start.type.params.length}`);
    }
    if (start.type.results.length !== 1 ||
            (start.type.results[0] !== 'i64' && start.type.results[0] !== 'i32')) {
        fail(`'_start' must return one exit code, got (${start.type.results.join(', ') || 'void'})`);
    }

    const memory = (report.exportDetails || []).find((entry) => entry.name === 'memory');
    if (!memory || memory.kind !== 'memory') fail("export 'memory' is not a memory");
    const table = (report.exportDetails || []).find((entry) => entry.name === '__indirect_function_table');
    if (!table || table.kind !== 'table') fail("export '__indirect_function_table' is not a table");

    const pages = readMemoryPages(fs.readFileSync(modulePath));
    if (pages < minPages) fail(`memory has ${pages} pages, need at least ${minPages}`);

    return {
        path: modulePath,
        valid: true,
        imports: report.imports,
        exports: report.exports,
        pages,
        minPages,
        bytes: pages * PAGE_BYTES,
        size: report.size,
    };
}

function parseArgs(argv) {
    const opts = { module: null, minPages: DEFAULT_MIN_PAGES, json: false, help: false };
    for (let i = 0; i < argv.length; i++) {
        const arg = argv[i];
        if (arg === '-h' || arg === '--help') {
            opts.help = true;
        } else if (arg === '--json') {
            opts.json = true;
        } else if (arg === '--min-pages') {
            if (i + 1 >= argv.length) usage('--min-pages needs a value');
            opts.minPages = parseNumber(argv[++i], '--min-pages');
        } else if (arg.startsWith('--min-pages=')) {
            opts.minPages = parseNumber(arg.slice('--min-pages='.length), '--min-pages');
        } else if (arg.startsWith('-')) {
            usage(`unknown option '${arg}'`);
        } else if (opts.module === null) {
            opts.module = arg;
        } else {
            usage(`unexpected extra argument '${arg}'`);
        }
    }
    return opts;
}

function usage(message) {
    process.stderr.write(`inspect: ${message}\n` + USAGE + '\n');
    process.exit(2);
}

function parseNumber(text, what) {
    const value = Number(String(text).trim());
    if (!Number.isInteger(value) || value < 0) usage(`${what} expects a non-negative integer, got '${text}'`);
    return value;
}

const USAGE = `usage: node inspect.mjs <app.c6wasm> [--min-pages N] [--json]
  --min-pages N   minimum initial linear-memory pages (default ${DEFAULT_MIN_PAGES})
  --json          print the contract report as JSON`;

function main() {
    const opts = parseArgs(process.argv.slice(2));
    if (opts.help) {
        process.stdout.write(`${USAGE}\n`);
        return 0;
    }
    if (opts.module === null) usage('missing module path');
    try {
        const report = checkModule(opts.module, opts.minPages);
        if (opts.json) process.stdout.write(`${JSON.stringify(report, null, 2)}\n`);
        else {
            process.stdout.write(
                `ok: ${report.path} (imports=${report.imports.length} exports=${report.exports.length} ` +
                    `memory=${report.pages} pages)\n`
            );
        }
        return 0;
    } catch (error) {
        const message = error instanceof ContractError ? error.message : (error && error.message) || String(error);
        process.stderr.write(`inspect: ${opts.module}: ${message}\n`);
        return 1;
    }
}

process.exitCode = main();