#!/bin/bash
# 外部と通信するコードが入っていないことを確かめる。
# このアプリは開いた URL（どのサイトを見たか）を扱うので、ネットワークを使う部品は一切入れない方針。
# URL を扱うアプリなので "https://" という文字列は出てくる。代わりに通信に使う部品と書き方を調べる。
set -euo pipefail
cd "$(dirname "$0")/.."

pattern='URLSession|NWConnection|NWPathMonitor|import Network|CFNetwork|CFStream|SCNetworkReachability|WKWebView|import WebKit|NSURLConnection|socket\(|getaddrinfo|contentsOf: *URL\(string|XMLHttpRequest|fetch\(|WebSocket'

if grep -RInE "$pattern" Sources js/runtime.js Package.swift; then
  echo "ネットワークを使うコードが見つかりました。上の行を確認してください。" >&2
  exit 1
fi

# 外部ライブラリを使わない方針（Package.swift に dependencies を書かない）。
if grep -nE '\.package\(' Package.swift; then
  echo "外部パッケージが追加されています。" >&2
  exit 1
fi

echo "OK: 外部通信のコードと外部パッケージはありません"
