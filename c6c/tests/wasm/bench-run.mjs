#!/usr/bin/env node
/**
 * bench-run.mjs —— wasm 基准的 node 侧测量器（bench-vs-clang.sh 的肚子里）。
 *
 *   node c6c/tests/wasm/bench-run.mjs --module x.wasm --entry _start [--runs 9] [--warmup 2]
 *
 * 输出（stdout 一行 JSON，别的什么都不写）：
 *   {module, entry, checksum, compileMs, instantiateMs, instantiateMsAll:{min,median,max},
 *    runMs:{min,median,max}, runs, warmup, bytes, imports, host:{...}}
 *     checksum       guest 入口返回值的低 32 位（c6c 的 `_start` 返回 i64 → BigInt；
 *                    clang 的 `main` 返回 i32 → number；两边统一成 32 位无符号再比）
 *     instantiateMs  实例化耗时中位数（ms，单独计时）
 *     runMs          只包住"调用 guest 入口那一次"的耗时（ms，min/median/max）
 *
 * 口径：
 *   * 每组先 warmup 2 次（实例化 + 调一次入口，整段丢掉），再测 --runs 次；
 *   * 每次测量都**新建实例**（新线性内存、guest 从清零状态起跑），
 *     所以每个 fixture 都必须是"重跑结果不变"的纯计算程序；
 *   * 计时只包住入口那一次调用，实例化/编译各自分开计时；用 hrtime.bigint()
 *     拿亚毫秒精度，不用 Date.now()。
 *
 * 宿主（两条路，都是"同一个 node 宿主、同一个 V8 引擎"）：
 *   1. c6c 产物导入 `linux.syscall`，必须先有一个实现它的宿主才能实例化。
 *      这里**先**用 linux-host.mjs 的 runWasm 真跑一遍（真人宿主：验证模块结构、
 *      确认 `_start` 能跑、顺手核对它 8 位退出码与校验和低字节一致）；
 *      但 runWasm 把返回值截成 8 位进程退出码，而且它把"实例化 + 跑完整个程序"
 *      打成一段，拿不到干净的分项计时，所以**计量**走下面第 2 条。
 *   2. 纯 `WebAssembly.instantiate` 路径：裸 `new WebAssembly.Instance(module, imports)`，
 *      imports 只按模块声明的形状补一个 stub。纯计算 fixture 一次都不会调到它
 *      （真调到了就抛错——那说明这个 fixture 不该进基准）。
 *      clang 的产物是零导入模块，本来就走这条路：runWasm 要求模块导出 `memory`
 *      **和** `_start: () -> i64`，而 clang 只导出 `main`，实测直接抛
 *      WasmStructureError（"module does not export '_start'"），所以没法共用一个
 *      入口函数；共用的是同一个测量循环、同一个计时口径。
 *
 * 退出码：0 正常；2 参数/模块/宿主问题（stderr 上 `bench-run: <原因>`）。
 */

import fs from 'node:fs';
import process from 'node:process';
import { runWasm } from './linux-host.mjs';

const USAGE = `usage: node bench-run.mjs --module <x.wasm> --entry <_start|main> [--runs 9] [--warmup 2]

  --module <path>   wasm32 模块（c6c 的 .c6wasm 或 clang 出来的 .wasm）
  --entry <name>    guest 入口：c6c 产物是 _start，clang 产物是 main
  --runs <n>        测量次数（默认 9；中位数取这 n 次的）
  --warmup <n>      预热次数（默认 2，不计入结果）
  -h, --help        显示本帮助

输出一行 JSON 到 stdout；错误走 stderr，退出码 2。`;

function fail(reason) {
    process.stderr.write(`bench-run: ${reason}\n`);
    process.exit(2);
}

function parseArgs(argv) {
    const opts = { module: null, entry: null, runs: 9, warmup: 2, help: false };

    for (let i = 0; i < argv.length; i++) {
        const arg = argv[i];
        const takeValue = (what) => {
            if (i + 1 >= argv.length) fail(`${what} 需要一个值（--help 看用法）`);
            return argv[++i];
        };
        if (arg === '-h' || arg === '--help') {
            opts.help = true;
        } else if (arg === '--module') {
            opts.module = takeValue('--module');
        } else if (arg.startsWith('--module=')) {
            opts.module = arg.slice('--module='.length);
        } else if (arg === '--entry') {
            opts.entry = takeValue('--entry');
        } else if (arg.startsWith('--entry=')) {
            opts.entry = arg.slice('--entry='.length);
        } else if (arg === '--runs') {
            opts.runs = parseCount(takeValue('--runs'), '--runs');
        } else if (arg.startsWith('--runs=')) {
            opts.runs = parseCount(arg.slice('--runs='.length), '--runs');
        } else if (arg === '--warmup') {
            opts.warmup = parseCount(takeValue('--warmup'), '--warmup', 0);
        } else if (arg.startsWith('--warmup=')) {
            opts.warmup = parseCount(arg.slice('--warmup='.length), '--warmup', 0);
        } else if (arg.startsWith('-')) {
            fail(`不认识的选项 '${arg}'（--help 看用法）`);
        } else {
            fail(`多余的参数 '${arg}'（模块用 --module 指定）`);
        }
    }
    return opts;
}

function parseCount(text, what, min = 1) {
    const value = Number(String(text).trim());
    if (!Number.isInteger(value) || value < min) fail(`${what} 需要 ≥${min} 的整数，收到 '${text}'`);
    return value;
}

function median(values) {
    const sorted = [...values].sort((a, b) => a - b);
    const n = sorted.length;
    if (n === 0) return 0;
    return n % 2 === 1 ? sorted[(n - 1) / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2;
}

const ms = (from, to) => Number(to - from) / 1e6;

/** guest 返回值统一成 32 位无符号：i64 → 低 32 位；i32 → 同样的位模式。 */
function toU32(value, entry) {
    if (typeof value === 'bigint') return Number(BigInt.asUintN(32, value));
    if (typeof value === 'number') return value >>> 0;
    fail(`入口 '${entry}' 没有返回整数（拿到 ${value === undefined ? 'undefined/void' : typeof value}）；`
        + '基准 fixture 的 main 必须把校验和当返回值');
    return 0;
}

/**
 * 按模块自己声明的导入形状补 stub。只有函数导入能这样补；内存/表/全局导入
 * 意味着这不是"纯计算模块"，直接报错而不是悄悄跑出个假数字。
 */
function stubImports(module) {
    const imports = {};
    for (const entry of WebAssembly.Module.imports(module)) {
        if (entry.kind !== 'function') {
            fail(`模块导入非函数成员 ${entry.module}.${entry.name}（kind=${entry.kind}），`
                + '基准只测"零导入或只导入 syscall 函数"的纯计算模块');
        }
        if (!imports[entry.module]) imports[entry.module] = {};
        imports[entry.module][entry.name] = () => {
            throw new Error(`bench fixture 调到了宿主 import ${entry.module}.${entry.name}`
                + '（纯计算基准不该依赖宿主能力）');
        };
    }
    return imports;
}

function main() {
    const opts = parseArgs(process.argv.slice(2));
    if (opts.help) {
        process.stdout.write(`${USAGE}\n`);
        return 0;
    }
    if (!opts.module) fail(`缺少 --module\n${USAGE}`);
    if (!opts.entry) fail(`缺少 --entry（c6c 产物用 _start，clang 产物用 main）\n${USAGE}`);

    let bytes;
    try {
        bytes = fs.readFileSync(opts.module);
    } catch (error) {
        fail(`读不了模块 '${opts.module}': ${(error && error.message) || error}`);
    }

    // --- 编译单独计时（一次）：实例化耗时不能把 module 编译算进去 ---
    const compileStart = process.hrtime.bigint();
    let module;
    try {
        module = new WebAssembly.Module(bytes);
    } catch (error) {
        fail(`模块编译不了（${(error && error.message) || error}）`);
    }
    const compileMs = ms(compileStart, process.hrtime.bigint());
    const importNames = WebAssembly.Module.imports(module).map((e) => `${e.module}.${e.name}`);

    // --- 1. 有导入的模块（c6c 产物）：先用 linux-host 的 runWasm 真跑一遍 ---
    let host = { kind: 'bare-instance', validated: false, imports: importNames };
    if (importNames.length > 0) {
        let result;
        try {
            result = runWasm(opts.module, { argv: [opts.module] });
        } catch (error) {
            fail(`linux-host.runWasm 跑不起来 '${opts.module}': ${(error && error.message) || error}`);
        }
        host = {
            kind: 'linux-host+stub-timing',
            validated: true,
            imports: importNames,
            syscalls: result.syscalls,
            exit8: result.exitCode,
        };
    }

    // --- 2. 计时：每次测量新建实例、只包住入口调用 ---
    const imports = stubImports(module);
    const checksums = new Set();
    const instantiateSamples = [];
    const runSamples = [];

    const once = () => {
        const t0 = process.hrtime.bigint();
        const instance = new WebAssembly.Instance(module, imports);
        const t1 = process.hrtime.bigint();
        const entry = instance.exports[opts.entry];
        if (typeof entry !== 'function') {
            fail(`模块没有导出函数 '${opts.entry}'（有：${Object.keys(instance.exports).join(', ')}）`);
        }
        const value = toU32(entry(), opts.entry);
        const t2 = process.hrtime.bigint();
        checksums.add(value);
        return { instantiate: ms(t0, t1), run: ms(t1, t2) };
    };

    for (let i = 0; i < opts.warmup; i++) once();
    for (let i = 0; i < opts.runs; i++) {
        const sample = once();
        instantiateSamples.push(sample.instantiate);
        runSamples.push(sample.run);
    }

    if (checksums.size !== 1) {
        fail(`同一个模块重跑出了 ${checksums.size} 个不同校验和（${[...checksums].join(',')}）；`
            + 'fixture 必须是确定性的纯计算程序');
    }
    const checksum = [...checksums][0];

    // runWasm 的 8 位退出码 = `_start` 返回值的低字节；对不上说明两条宿主路径分叉了。
    if (host.validated && (checksum & 0xff) !== host.exit8) {
        fail(`linux-host 退出码 ${host.exit8} 与校验和低字节 ${checksum & 0xff} 不一致；`
            + '真宿主与计时路径跑出了不同结果');
    }

    const report = {
        module: opts.module,
        entry: opts.entry,
        bytes: bytes.length,
        checksum,
        compileMs,
        instantiateMs: median(instantiateSamples),
        instantiateMsAll: {
            min: Math.min(...instantiateSamples),
            median: median(instantiateSamples),
            max: Math.max(...instantiateSamples),
        },
        runMs: {
            min: Math.min(...runSamples),
            median: median(runSamples),
            max: Math.max(...runSamples),
        },
        runs: opts.runs,
        warmup: opts.warmup,
        imports: importNames,
        host,
    };
    process.stdout.write(`${JSON.stringify(report)}\n`);
    return 0;
}

process.exitCode = main();