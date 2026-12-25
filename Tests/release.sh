#!/bin/bash
# 本地模拟标签、发布资产和证书，全程不访问 GitHub。
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp VERSION "$tmp/"
cd "$tmp"
export PATH="$tmp:$PATH" GITHUB_REPOSITORY=sample/shiyi
git init -q
git add VERSION
git -c user.name=Sample -c user.email=test@example.invalid commit -qm initial
sha=$(git rev-parse HEAD)
tag="v$(cat VERSION)"
git -c user.name=Sample -c user.email=test@example.invalid tag -a "$tag" -m sample
cat > gh <<'MOCK'
#!/bin/bash
case "$1" in
    api) [[ "$STATE" != failure ]] || exit 1
         if [[ "$STATE" != new ]]; then echo "v$(cat VERSION)"; fi ;;
    release) if [[ "$STATE" == duplicate ]]; then echo "shiyi-$(cat VERSION).dmg"; fi ;;
    *) exit 1 ;;
esac
MOCK
printf '#!/bin/bash\nexit 0\n' > security
chmod +x gh security
check() { bash "$root/scripts/release-check.sh" "$1" "$2" --assets; }
reject() { if "$@" >/dev/null 2>&1; then echo "未拦截 $*"; exit 1; fi; }
export STATE=new
reject check v9.9.9 "$sha"
reject check "$tag" 0000000
[[ "$(check "$tag" "$sha")" == new ]]
STATE=existing
[[ "$(check "$tag" "$sha")" == existing ]]
STATE=duplicate
reject check "$tag" "$sha"
STATE=failure
reject check "$tag" "$sha"
reject env SHIYI_REQUIRE_SIGNING=1 bash "$root/scripts/signing-identity.sh"
[[ "$(bash "$root/scripts/signing-identity.sh" 2>/dev/null)" == - ]]
echo "PASS: 标签、提交、已有安装包、查询失败、缺失证书及临时签名"
