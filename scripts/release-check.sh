#!/bin/bash
set -euo pipefail
version=$(cat VERSION)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "VERSION 格式错误"; exit 1; }
tag="v$version"
[[ "$1" == "$tag" ]] || { echo "标签与 VERSION 不一致"; exit 1; }
target=$(git rev-parse --verify "refs/tags/$tag^{commit}")
[[ "$target" == "$2" && "$target" == "$(git rev-parse HEAD)" ]] || { echo "标签、工作区与发布提交不一致"; exit 1; }
if [[ "${3:-}" == "--assets" ]]; then
    # 查询失败不能当作没有发布记录。
    releases=$(gh api --paginate "repos/$GITHUB_REPOSITORY/releases" --jq '.[].tag_name')
    if grep -Fxq "$tag" <<< "$releases"; then
        assets=$(gh release view "$tag" --json assets --jq '.assets[].name')
        if grep -Fxq "shiyi-$version.dmg" <<< "$assets"; then
            echo "同版本安装包已存在，停止发布"
            exit 1
        fi
        echo existing
    else
        echo new
    fi
fi
