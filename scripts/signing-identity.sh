#!/bin/bash
set -euo pipefail
if security find-identity -v -p codesigning | grep -F '"shiyi-dev"' >/dev/null; then
    echo shiyi-dev
elif [[ "${SHIYI_REQUIRE_SIGNING:-0}" == 1 ]]; then
    echo "已配置发布证书，但找不到有效的 shiyi-dev 签名身份" >&2
    exit 1
else
    echo "未找到 shiyi-dev，使用临时签名" >&2
    echo -
fi
