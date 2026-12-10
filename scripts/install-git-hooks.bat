@echo off
REM 启用仓库自带的 Git 钩子（提交前 gitleaks 扫描）。
REM 用法：scripts\install-git-hooks.bat
setlocal
cd /d "%~dp0.."
if errorlevel 1 exit /b 1

git config core.hooksPath .githooks
if errorlevel 1 (
  echo [ERROR] 无法设置 core.hooksPath
  exit /b 1
)
echo [OK] core.hooksPath = .githooks

where gitleaks >nul 2>nul
if errorlevel 1 (
  echo [提示] 未安装 gitleaks，钩子会跳过扫描。安装方式：
  echo   scoop install gitleaks
  echo   或 winget install Gitleaks.Gitleaks
  echo   或从 GitHub Releases 下载 gitleaks.exe 并加入 PATH
) else (
  echo [OK] gitleaks 已在 PATH 中
)
exit /b 0
