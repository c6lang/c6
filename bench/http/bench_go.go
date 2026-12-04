// 异步 HTTP 基准：Go net/http
//
// 与 bench/http/bench_c6.c6、bench/http/bench_py.py、bench/http/tokio_http
// 同契约：监听 127.0.0.1:<argv[1]>，任意路径回同一个 13 字节 body，
// HTTP/1.1 keep-alive（net/http 默认），不开每请求日志。
// 单线程口径由运行脚本设 GOMAXPROCS=1，这里不自己设。
//
// 运行：GOMAXPROCS=1 go run bench/http/bench_go.go 18080
package main

import (
	"io"
	"log"
	"net/http"
	"os"
)

const body = "hello, world\n"

func main() {
	if len(os.Args) < 2 {
		os.Exit(2)
	}
	mux := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Content-Type", "text/plain")
		h.Set("Content-Length", "13")
		w.WriteHeader(http.StatusOK)
		w.Write([]byte(body))
	})
	srv := &http.Server{
		Addr:     "127.0.0.1:" + os.Args[1],
		Handler:  mux,
		ErrorLog: log.New(io.Discard, "", 0), // 不往 stderr 打日志
	}
	if err := srv.ListenAndServe(); err != nil {
		os.Exit(1)
	}
}
