//! 单线程 tokio HTTP/1.1 keep-alive 服务端，用于异步 HTTP 基准。
//!
//! 契约（四个语言实现一致）：
//! - 监听 127.0.0.1，端口取 argv[1]；
//! - 任意路径回同一响应，`Connection: keep-alive`；
//! - 每连接 1024 字节读缓冲，处理请求跨多次 read 的分片；
//! - 任意 IO 错误 / 对端关闭即安静退出该连接任务；
//! - 不打印每请求日志。

use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};

/// 固定响应，逐字节与其它三个实现一致（body 13 字节）。
const RESPONSE: &[u8] = b"HTTP/1.1 200 OK\r\n\
Content-Type: text/plain\r\n\
Content-Length: 13\r\n\
Connection: keep-alive\r\n\
\r\n\
hello, world\n";

/// 每连接读缓冲大小，四个实现统一。
const BUF_SIZE: usize = 1024;

const HEADERS_END: &[u8; 4] = b"\r\n\r\n";

/// 在 `buf` 中找请求头结束标记 `\r\n\r\n` 的起始下标。
fn find_headers_end(buf: &[u8]) -> Option<usize> {
    buf.windows(4).position(|w| w == HEADERS_END)
}

#[tokio::main(flavor = "current_thread")]
async fn main() {
    let port: u16 = match std::env::args().nth(1).and_then(|s| s.parse().ok()) {
        Some(port) => port,
        None => {
            eprintln!("usage: bench_tokio_http <port>");
            std::process::exit(2);
        }
    };

    let listener = match TcpListener::bind(("127.0.0.1", port)).await {
        Ok(listener) => listener,
        Err(err) => {
            eprintln!("bench_tokio_http: bind 127.0.0.1:{port} failed: {err}");
            std::process::exit(1);
        }
    };

    loop {
        match listener.accept().await {
            Ok((stream, _peer)) => {
                tokio::spawn(async move { serve_conn(stream).await });
            }
            // accept 级错误（如 EMFILE）不致命，继续服务已有连接。
            Err(_) => continue,
        }
    }
}

/// 单连接：keep-alive 循环解析请求头并回固定响应。
async fn serve_conn(mut stream: TcpStream) {
    let _ = stream.set_nodelay(true);

    let mut buf = vec![0u8; BUF_SIZE];
    let mut filled = 0usize;

    loop {
        // 先把缓冲区里已完整的请求（含一次 read 里粘到的多请求）全部处理掉。
        while let Some(pos) = find_headers_end(&buf[..filled]) {
            if stream.write_all(RESPONSE).await.is_err() {
                return;
            }
            let consumed = pos + HEADERS_END.len();
            // 多读的字节（下一个请求的前缀）前移保留，继续处理。
            buf.copy_within(consumed..filled, 0);
            filled -= consumed;
        }

        // 单请求头超过缓冲上限：不符合基准契约，直接断开。
        if filled == buf.len() {
            return;
        }

        match stream.read(&mut buf[filled..]).await {
            Ok(0) => return, // 对端关闭
            Ok(n) => filled += n,
            Err(_) => return, // 连接被重置等，安静退出该任务
        }
    }
}
