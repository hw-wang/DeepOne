#!/bin/sh
# 启用仓库自带的 Git 钩子（提交前 gitleaks 扫描）。
# 用法：./scripts/install-git-hooks.sh
set -eu

repo=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$repo"

git config core.hooksPath .githooks
chmod +x .githooks/pre-commit 2>/dev/null || true
echo "[OK] core.hooksPath = .githooks"

if command -v gitleaks >/dev/null 2>&1; then
  echo "[OK] gitleaks: $(command -v gitleaks)"
else
  echo "[提示] 未安装 gitleaks，钩子会跳过扫描。安装方式："
  echo "  macOS:        brew install gitleaks"
  echo "  Windows:      scoop install gitleaks   （或 winget install Gitleaks.Gitleaks）"
  echo "  Go 环境通用:  go install github.com/zricethezav/gitleaks/v8@latest"
fi
