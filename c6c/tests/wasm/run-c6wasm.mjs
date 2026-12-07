#!/usr/bin/env node
/**
 * run-c6wasm.mjs -- run a c6os wasm-linux program module (`.c6wasm`) on node.
 *
 *   node c6c/tests/wasm/run-c6wasm.mjs <app.c6wasm> [options]
 *
 * options:
 *   --argv <a> <b> ...   guest argv (host-side only; the ABI has no argv import)
 *   --stdin <file>       byte source for read(0); '-' reads the inherited stdin
 *   --heap-base <n>      brk(12) start (decimal or 0x...)
 *   --inspect            print the module import/export report as JSON, do not run
 *   -v, --verbose        note the guest exit code on stderr
 *   -h, --help
 *
 * Exit codes (stable; the wasm gate depends on them):
 *   0..255  guest exit code (from exit/exit_group, or `_start`'s return value)
 *   2       module structure / IO problem: bad binary, missing `memory` or
 *           `_start`, unreadable file ("c6wasm: <reason>")
 *   3       guest trap ("c6wasm: trap: <message>")
 */

import fs from 'node:fs';
import process from 'node:process';
import { inspect, runWasm, WasmStructureError } from './linux-host.mjs';

const EXIT_STRUCTURE = 2;
const EXIT_TRAP = 3;

const USAGE = `usage: node run-c6wasm.mjs <app.c6wasm> [--argv a b] [--stdin 文件] [--heap-base N]
  --argv <a> <b> ...   传给宿主的 argv（ABI 没有 argv 导入，仅记录）
  --stdin <file>       作为 read(0) 的字节源（'-' 表示继承 stdin）
  --heap-base <n>      brk(12) 起点，十进制或 0x 前缀
  --inspect            只打印模块 imports/exports JSON，不执行
  -v, --verbose        stderr 上标注 guest 退出码
  -h, --help           显示本帮助

退出码：guest 退出码 0..255 | 2 结构/IO 错误 | 3 guest trap`;

function fail(reason) {
    process.stderr.write(`c6wasm: ${reason}\n`);
    process.exit(EXIT_STRUCTURE);
}

function parseNumber(text, what) {
    if (text === undefined) return fail(`${what} needs a value`);
    const cleaned = String(text).trim().replace(/_/g, '');
    const value = Number(cleaned);
    if (!Number.isFinite(value) || value < 0) return fail(`${what} expects a non-negative number, got '${text}'`);
    return Math.trunc(value);
}

function parseArgs(argv) {
    const opts = { module: null, argv: [], stdin: null, heapBase: null, inspect: false, verbose: false, help: false };
    for (let i = 0; i < argv.length; i++) {
        const arg = argv[i];
        if (arg === '-h' || arg === '--help') {
            opts.help = true;
        } else if (arg === '--inspect') {
            opts.inspect = true;
        } else if (arg === '-v' || arg === '--verbose') {
            opts.verbose = true;
        } else if (arg === '--argv') {
            while (i + 1 < argv.length && !argv[i + 1].startsWith('--')) opts.argv.push(argv[++i]);
        } else if (arg.startsWith('--argv=')) {
            opts.argv.push(arg.slice('--argv='.length));
        } else if (arg === '--stdin') {
            if (i + 1 >= argv.length) fail('--stdin needs a file name');
            opts.stdin = argv[++i];
        } else if (arg.startsWith('--stdin=')) {
            opts.stdin = arg.slice('--stdin='.length);
        } else if (arg === '--heap-base') {
            opts.heapBase = parseNumber(argv[++i], '--heap-base');
        } else if (arg.startsWith('--heap-base=')) {
            opts.heapBase = parseNumber(arg.slice('--heap-base='.length), '--heap-base');
        } else if (arg.startsWith('-')) {
            fail(`unknown option '${arg}' (try --help)`);
        } else if (opts.module === null) {
            opts.module = arg;
        } else {
            fail(`unexpected extra argument '${arg}'`);
        }
    }
    return opts;
}

function main() {
    const opts = parseArgs(process.argv.slice(2));
    if (opts.help) {
        process.stdout.write(`${USAGE}\n`);
        return 0;
    }
    if (opts.module === null) {
        fail(`missing module path\n${USAGE}`);
    }

    if (opts.inspect) {
        const report = inspect(opts.module);
        const printable = {
            imports: report.imports,
            exports: report.exports,
            valid: report.valid,
            syscall: report.syscall,
            size: report.size,
            error: report.error,
        };
        process.stdout.write(`${JSON.stringify(printable, null, 2)}\n`);
        return report.valid ? 0 : EXIT_STRUCTURE;
    }

    let stdin = Buffer.alloc(0);
    if (opts.stdin !== null) {
        try {
            stdin = opts.stdin === '-' ? fs.readFileSync(0) : fs.readFileSync(opts.stdin);
        } catch (error) {
            fail(`cannot read stdin file '${opts.stdin}': ${(error && error.message) || error}`);
        }
    }

    let result;
    try {
        result = runWasm(opts.module, {
            argv: [opts.module, ...opts.argv],
            stdin,
            cwd: process.cwd(),
            heapBase: opts.heapBase === null ? undefined : opts.heapBase,
            stdio: { out: process.stdout, err: process.stderr },
        });
    } catch (error) {
        if (error instanceof WasmStructureError) {
            process.stderr.write(`c6wasm: ${error.message}\n`);
            return EXIT_STRUCTURE;
        }
        const message = (error && (error.message || String(error))) || 'unknown failure';
        process.stderr.write(`c6wasm: trap: ${message}\n`);
        return EXIT_TRAP;
    }

    if (opts.verbose) {
        const details = [];
        if (result.unimplementedSyscalls.length) details.push(`enosys syscalls: ${result.unimplementedSyscalls.join(',')}`);
        if (result.unimplementedImports.length) details.push(`stubbed imports: ${result.unimplementedImports.join(',')}`);
        process.stderr.write(
            `c6wasm: exit ${result.exitCode} (syscalls=${result.syscalls}` +
                `${details.length ? `, ${details.join('; ')}` : ''})\n`
        );
    }
    return result.exitCode & 0xff;
}

process.exitCode = main();