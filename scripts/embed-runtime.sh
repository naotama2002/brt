#!/bin/bash
# js/runtime.js を Swift のソース（Sources/RouterCore/RuntimeScript.swift）に埋め込む。
# アプリを1つのファイルにまとめるため、JavaScript は Swift の文字列として持つ。
#   ./scripts/embed-runtime.sh          # 作り直す
#   ./scripts/embed-runtime.sh --check  # 作り直しが要るかだけ確かめる（CI 用）
set -euo pipefail
cd "$(dirname "$0")/.."

out="Sources/RouterCore/RuntimeScript.swift"
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

if grep -q '"""##' js/runtime.js; then
  echo 'js/runtime.js に """## が含まれていて埋め込めません' >&2
  exit 1
fi

{
  echo '// このファイルは ./scripts/embed-runtime.sh が js/runtime.js から作ります。直接編集しないでください。'
  echo '// swiftlint:disable all'
  echo ''
  echo 'enum RuntimeScript {'
  echo '    static let source = ##"""'
  cat js/runtime.js
  echo '"""##'
  echo '}'
} > "$tmp"

if [[ "${1:-}" == "--check" ]]; then
  if ! cmp -s "$tmp" "$out"; then
    echo "$out が js/runtime.js と合っていません。./scripts/embed-runtime.sh を実行してください。" >&2
    exit 1
  fi
  echo "OK: $out は js/runtime.js と同じです"
  exit 0
fi

cp "$tmp" "$out"
echo "作りました: $out"
