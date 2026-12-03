#!/usr/bin/env python3
"""打开 N 条空闲 TCP 连接并保持 T 秒，给 HTTP 基准量「RSS / 空闲连接」用。

    python3 bench/http/idle_hold.py <port> <n> <seconds>

只 connect 到 127.0.0.1:<port>，**不发送也不读取任何字节**（服务端应该一直
等请求头），time.sleep(seconds) 之后关闭全部连接。单连接超时 10 s。

退出码：
    0   n 条连接全部建立并保持完毕
    1   第 k 条连接失败（打印原因并提示 ulimit -n）
    2   参数不对

n 超过 `ulimit -n` 时 socket()/connect() 会拿到 EMFILE/ENFILE，这里会明确提示
提高限制，让 run.sh 能把 RSS 段标记成「跳过」而不是误判成服务端挂掉。
"""
import socket
import sys
import time

HOST = "127.0.0.1"
CONNECT_TIMEOUT = 10.0


def usage(msg):
    print("idle_hold: %s" % msg, file=sys.stderr)
    print("用法: idle_hold.py <port> <n> <seconds>", file=sys.stderr)
    raise SystemExit(2)


def fail(index, count, port, exc, held):
    """第 index+1 条连接失败：打印原因 + 可操作的提示，然后 exit 1。"""
    print(
        "idle_hold: 第 %d/%d 条连接失败 (127.0.0.1:%d): %s"
        % (index + 1, count, port, exc),
        file=sys.stderr,
    )
    if held == 0:
        print(
            "idle_hold: 一条都没建起来，先确认服务端在监听该端口",
            file=sys.stderr,
        )
    if exc.errno in (24, 23):  # EMFILE / ENFILE
        print(
            "idle_hold: fd 用完了（已建立 %d 条）。用 `ulimit -n %d` 提高上限，"
            "或调小连接数" % (held, held + 64),
            file=sys.stderr,
        )
    elif held > 0:
        print(
            "idle_hold: 已建立 %d 条。若报 'Too many open files'，用 "
            "`ulimit -n %d` 提高上限（或调小连接数）" % (held, held + 64),
            file=sys.stderr,
        )
    raise SystemExit(1)


def main(argv):
    if len(argv) != 4:
        usage("需要 3 个参数，收到 %d 个" % (len(argv) - 1))

    try:
        port = int(argv[1])
        count = int(argv[2])
        seconds = float(argv[3])
    except ValueError:
        usage("参数不是数字: %r" % (argv[1:],))

    if not 1 <= port <= 65535:
        usage("端口越界: %d" % port)
    if count < 0:
        usage("连接数不能为负: %d" % count)
    if seconds < 0:
        usage("保持秒数不能为负: %s" % seconds)

    socks = []
    try:
        for i in range(count):
            # socket() 本身也可能因为 fd 用完而失败，所以两个调用都要接住。
            sock = None
            try:
                sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                sock.settimeout(CONNECT_TIMEOUT)
                sock.connect((HOST, port))
            except OSError as exc:
                if sock is not None:
                    try:
                        sock.close()
                    except OSError:
                        pass
                fail(i, count, port, exc, len(socks))
            socks.append(sock)

        print(
            "idle_hold: %d 条空闲连接已建立，保持 %.1f s" % (len(socks), seconds),
            file=sys.stderr,
        )
        sys.stderr.flush()
        if seconds > 0:
            time.sleep(seconds)
    finally:
        # 正常结束、timeout 被杀、SIGINT 都在这里回收（SIGTERM 由内核回收）。
        for sock in socks:
            try:
                sock.close()
            except OSError:
                pass
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main(sys.argv))
    except KeyboardInterrupt:
        raise SystemExit(130)
