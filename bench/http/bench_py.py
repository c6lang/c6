#!/usr/bin/env python3
# 异步 HTTP 基准：Python asyncio
#
# 与 bench/http/bench_go.go、bench/http/bench_c6.c6、bench/http/tokio_http
# 同契约：监听 127.0.0.1:<argv[1]>，任意路径回同一个 13 字节 body，
# HTTP/1.1 keep-alive，单事件循环，不打印每请求日志。
#
# 运行：python3 bench/http/bench_py.py 18080

import asyncio
import socket
import sys

# 与四语言契约逐字节一致的响应（body 13 字节，末尾一个 \n）
RESP = b"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 13\r\nConnection: keep-alive\r\n\r\nhello, world\n"


async def handle(reader, writer):
    # 小响应立刻写出，禁用 Nagle，避免延迟合包
    sock = writer.get_extra_info("socket")
    if sock is not None:
        try:
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        except OSError:
            pass
    try:
        while True:
            # 只关心请求头结束位置；请求体不在契约里，缓冲里多读的字节
            # 由 StreamReader 留给下一次 readuntil
            try:
                await reader.readuntil(b"\r\n\r\n")
            except (asyncio.IncompleteReadError, ConnectionResetError):
                break
            writer.write(RESP)
            await writer.drain()
    except (ConnectionResetError, BrokenPipeError):
        pass
    finally:
        writer.close()


async def main():
    if len(sys.argv) < 2:
        print("usage: bench_py.py <port>", file=sys.stderr)
        sys.exit(2)
    server = await asyncio.start_server(
        handle, "127.0.0.1", int(sys.argv[1]), backlog=512
    )
    await server.serve_forever()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
