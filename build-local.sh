#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "$ROOT_DIR"

usage() {
  cat <<'USAGE'
本地编译脚本（替代 GitHub Action）。

用法:
  ./build-local.sh -c <CONFIG> [选项]

必选参数:
  -c, --config       编译配置名（如: IPQ60XX-WIFI / IPQ807X-WIFI / MEDIATEK / X86）

可选参数:
  -s, --source       源码仓库（默认: VIKINGYFY/immortalwrt）
  -b, --branch       源码分支（默认: main）
  -t, --theme        默认主题（默认: argon）
  -n, --name         主机名（默认: ImmortalWRT）
      --ssid         WiFi 名称（默认: ImmortalWRT）
      --word         WiFi 密码（默认: 12345678）
      --ip           默认 IP（默认: 192.168.1.1）
      --package      追加到 .config 的包配置（可直接传字符串，支持换行）
      --package-file 从文件读取包配置并追加到 .config
      --mount-dir    本地缓存目录（默认: /mnt/build_wrt）
      --test         仅生成配置，不编译
      --clean        开始前删除当前 CONFIG-BRANCH 的本地源码目录
  -h, --help         查看帮助
USAGE
}

WRT_CONFIG=""
WRT_SOURCE="VIKINGYFY/immortalwrt"
WRT_BRANCH="main"
WRT_THEME="argon"
WRT_NAME="ImmortalWRT"
WRT_SSID="ImmortalWRT"
WRT_WORD="12345678"
WRT_IP="192.168.1.1"
WRT_PACKAGE=""
PACKAGE_FILE=""
MOUNT_DIR="/mnt/build_wrt"
WRT_TEST="false"
FORCE_CLEAN="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    -c|--config) WRT_CONFIG="$2"; shift 2 ;;
    -s|--source) WRT_SOURCE="$2"; shift 2 ;;
    -b|--branch) WRT_BRANCH="$2"; shift 2 ;;
    -t|--theme) WRT_THEME="$2"; shift 2 ;;
    -n|--name) WRT_NAME="$2"; shift 2 ;;
    --ssid) WRT_SSID="$2"; shift 2 ;;
    --word) WRT_WORD="$2"; shift 2 ;;
    --ip) WRT_IP="$2"; shift 2 ;;
    --package) WRT_PACKAGE="$2"; shift 2 ;;
    --package-file) PACKAGE_FILE="$2"; shift 2 ;;
    --mount-dir) MOUNT_DIR="$2"; shift 2 ;;
    --test) WRT_TEST="true"; shift ;;
    --clean) FORCE_CLEAN="true"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1"; usage; exit 1 ;;
  esac
done

if [[ -z "$WRT_CONFIG" ]]; then
  echo "错误: 必须指定 --config"
  usage
  exit 1
fi

if [[ ! -f "$ROOT_DIR/config/$WRT_CONFIG.txt" ]]; then
  echo "错误: 不存在配置文件 config/$WRT_CONFIG.txt"
  exit 1
fi

if [[ -n "$PACKAGE_FILE" ]]; then
  [[ -f "$PACKAGE_FILE" ]] || { echo "错误: package file 不存在: $PACKAGE_FILE"; exit 1; }
  WRT_PACKAGE+=$'\n'"$(cat "$PACKAGE_FILE")"
fi

need_cmds=(git make find grep sed cut tr date nproc)
for cmd in "${need_cmds[@]}"; do
  command -v "$cmd" >/dev/null || { echo "错误: 缺少命令 $cmd"; exit 1; }
done

if ! command -v dos2unix >/dev/null; then
  echo "[WARN] dos2unix 未安装，将用 sed 去掉 CRLF。"
fi

export GITHUB_WORKSPACE="$ROOT_DIR"
export WRT_CONFIG WRT_THEME WRT_NAME WRT_SSID WRT_WORD WRT_IP WRT_PACKAGE WRT_TEST
export WRT_REPO="https://github.com/${WRT_SOURCE}.git"
export WRT_BRANCH
export WRT_DATE="$(TZ=UTC-8 date +"%y.%m.%d_%H.%M.%S")"
export WRT_MARK="local"
export WRT_VER="${WRT_SOURCE}-${WRT_BRANCH}"
export WRT_TARGET="$(grep -m 1 -oP '^CONFIG_TARGET_\K[\w]+(?==y)' "$ROOT_DIR/config/$WRT_CONFIG.txt" | tr '[:lower:]' '[:upper:]')"
export WRT_KVER="none"
export WRT_LIST="none"

mkdir -p "$MOUNT_DIR/source"
SOURCE_DIR="$MOUNT_DIR/source/${WRT_CONFIG}-${WRT_BRANCH}"

if [[ "$FORCE_CLEAN" == "true" ]]; then
  rm -rf "$SOURCE_DIR"
fi

if [[ ! -d "$SOURCE_DIR/.git" ]]; then
  echo "[INFO] 首次拉取源码到 $SOURCE_DIR"
  rm -rf "$SOURCE_DIR"
  git clone --single-branch --branch "$WRT_BRANCH" "$WRT_REPO" "$SOURCE_DIR"
else
  echo "[INFO] 复用本地源码: $SOURCE_DIR"
  git -C "$SOURCE_DIR" remote set-url origin "$WRT_REPO"
  git -C "$SOURCE_DIR" fetch --prune origin "$WRT_BRANCH"
  git -C "$SOURCE_DIR" reset --hard "origin/$WRT_BRANCH"
  git -C "$SOURCE_DIR" clean -fdx
fi

rm -rf "$ROOT_DIR/wrt"
ln -s "$SOURCE_DIR" "$ROOT_DIR/wrt"

cd "$ROOT_DIR/wrt"
export WRT_HASH="$(git log -1 --pretty=format:'%h')"

PROJECT_MIRRORS_FILE="./scripts/projectsmirrors.json"
if [[ -f "$PROJECT_MIRRORS_FILE" ]]; then
  sed -i '/.cn\//d; /tencent/d; /aliyun/d' "$PROJECT_MIRRORS_FILE"
fi

cd "$ROOT_DIR"
if command -v dos2unix >/dev/null; then
  find ./ -maxdepth 3 -type f -iregex ".*\(txt\|sh\)$" -exec dos2unix {} \; -exec chmod +x {} \;
else
  find ./ -maxdepth 3 -type f -iregex ".*\(txt\|sh\)$" -exec sed -i 's/\r$//' {} \; -exec chmod +x {} \;
fi

cd "$ROOT_DIR/wrt"
./scripts/feeds update -a
./scripts/feeds install -a

cd "$ROOT_DIR/wrt/package"
"$ROOT_DIR/scripts/packages.sh"
"$ROOT_DIR/scripts/handles.sh"

cd "$ROOT_DIR/wrt"
cat "$ROOT_DIR/config/$WRT_CONFIG.txt" "$ROOT_DIR/config/GENERAL.txt" >> .config
"$ROOT_DIR/scripts/settings.sh"
make defconfig -j"$(nproc)"

if [[ "$WRT_TEST" != "true" ]]; then
  make download -j"$(nproc)"
  make -j"$(nproc)" || make -j1 V=s
fi

mkdir -p "$ROOT_DIR/output"
UPLOAD_DIR="$ROOT_DIR/output/${WRT_CONFIG}_${WRT_DATE}"
mkdir -p "$UPLOAD_DIR"
cp -f ./.config "$UPLOAD_DIR/config_${WRT_CONFIG}_${WRT_VER}_${WRT_DATE}.txt"

if [[ "$WRT_TEST" != "true" ]]; then
  WRT_KVER="$(find ./bin/targets/ -type f -name "*.manifest" -exec grep -oP '^kernel - \K[\d\.]+' {} \;)"
  WRT_LIST="$(find ./bin/targets/ -type f -name "*.manifest" -exec grep -oP '^luci-(app|theme)[^ ]*' {} \; | tr '\n' ' ')"

  find ./bin/targets/ -iregex ".*\(buildinfo\|json\|sha256sums\|packages\)$" -exec rm -rf {} +

  while IFS= read -r -d '' FILE; do
    EXT=$(basename "$FILE" | cut -d '.' -f 2-)
    NAME=$(basename "$FILE" | cut -d '.' -f 1 | grep -io "\($WRT_TARGET\).*")
    NEW_FILE="${WRT_VER}_${NAME}_${WRT_DATE}.${EXT}"
    mv -f "$FILE" "$UPLOAD_DIR/$NEW_FILE"
  done < <(find ./bin/targets/ -type f -iname "*$WRT_TARGET*" -print0)

  find ./bin/targets/ -type f -exec mv -f {} "$UPLOAD_DIR"/ \;
fi

echo "[DONE] 输出目录: $UPLOAD_DIR"
echo "[INFO] 源码: $WRT_REPO"
echo "[INFO] 分支: $WRT_BRANCH"
echo "[INFO] 提交: $WRT_HASH"
echo "[INFO] 平台: $WRT_TARGET"
