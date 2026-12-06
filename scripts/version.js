#!/usr/bin/env node
/**
 * DeepOne 版本号管理工具
 *
 * 功能：
 * 1. 读取当前版本号
 * 2. 递增版本号（D / C / B / A）
 * 3. 验证版本号格式
 * 4. 生成 Release Notes
 */

const fs = require('fs');
const path = require('path');
const { execSync } = require('child_process');

// 路径配置
const PUBSPEC_PATH = path.join(__dirname, '../app/pubspec.yaml');
const VERSION_HISTORY_PATH = path.join(__dirname, '../VERSION_HISTORY.md');
const RELEASES_DIR = path.join(__dirname, '../releases');

/**
 * 解析版本号 "A.B.C.D"
 */
function parseVersion(versionString) {
  const match = versionString.match(/^(\d+)\.(\d+)\.(\d+)\.(\d+)$/);
  if (!match) {
    throw new Error(`Invalid version format: ${versionString}. Expected A.B.C.D`);
  }
  return {
    A: parseInt(match[1]),
    B: parseInt(match[2]),
    C: parseInt(match[3]),
    D: parseInt(match[4]),
    toString() {
      return `${this.A}.${this.B}.${this.C}.${String(this.D).padStart(3, '0')}`;
    }
  };
}

/**
 * 从 pubspec.yaml 读取当前版本号
 */
function getCurrentVersion() {
  const content = fs.readFileSync(PUBSPEC_PATH, 'utf8');
  const match = content.match(/^version:\s*(.+)$/m);
  if (!match) {
    throw new Error('Cannot find version in pubspec.yaml');
  }

  // 移除 Flutter 的 build number 部分（如果有 +xxx）
  const versionString = match[1].split('+')[0].trim();
  return parseVersion(versionString);
}

/**
 * 更新 pubspec.yaml 的版本号
 */
function updatePubspecVersion(version) {
  let content = fs.readFileSync(PUBSPEC_PATH, 'utf8');
  content = content.replace(
    /^version:\s*.+$/m,
    `version: ${version.toString()}`
  );
  fs.writeFileSync(PUBSPEC_PATH, content, 'utf8');
  console.log(`✓ Updated pubspec.yaml to version ${version.toString()}`);
}

/**
 * 递增版本号
 */
function incrementVersion(type, dshGoVersion = null, cProjectName = null) {
  const current = getCurrentVersion();
  const newVersion = { ...current };

  switch (type) {
    case 'D':
      newVersion.D += 1;
      break;
    case 'C':
      newVersion.C += 1;
      newVersion.D = 1; // D 重置为 001
      if (!cProjectName) {
        throw new Error('C increment requires --project-name');
      }
      break;
    case 'B':
      newVersion.B += 1;
      if (!dshGoVersion) {
        throw new Error('B increment requires --dsh-go-version');
      }
      break;
    case 'A':
      newVersion.A += 1;
      // A 递增时，B.C.D 保持不变
      break;
    default:
      throw new Error(`Invalid increment type: ${type}. Use A, B, C, or D`);
  }

  updatePubspecVersion(newVersion);
  return { current, new: newVersion, dshGoVersion, cProjectName };
}

/**
 * 生成 Release Notes
 */
function generateReleaseNotes(version, dshGoVersion, cProjectName) {
  const versionDir = path.join(RELEASES_DIR, version.toString());
  if (!fs.existsSync(versionDir)) {
    fs.mkdirSync(versionDir, { recursive: true });
  }

  const templatePath = path.join(RELEASES_DIR, 'RELEASE_NOTES_TEMPLATE.md');
  let template = fs.readFileSync(templatePath, 'utf8');

  const today = new Date().toISOString().split('T')[0];
  template = template
    .replace(/<版本号>/g, version.toString())
    .replace(/YYYY-MM-DD/, today)
    .replace(/<DSH Go 版本号>/g, dshGoVersion || '未知')
    .replace(/<C 项目名称>/g, cProjectName || '未指定');

  const notesPath = path.join(versionDir, 'RELEASE_NOTES.md');
  fs.writeFileSync(notesPath, template, 'utf8');
  console.log(`✓ Generated Release Notes: ${notesPath}`);
  return notesPath;
}

/**
 * CLI 入口
 */
function main() {
  const args = process.argv.slice(2);
  const command = args[0];

  try {
    switch (command) {
      case 'current':
        const current = getCurrentVersion();
        console.log(current.toString());
        break;

      case 'increment': {
        const type = args[1];
        const dshGoIndex = args.indexOf('--dsh-go-version');
        const projectIndex = args.indexOf('--project-name');
        const dshGoVersion = dshGoIndex >= 0 ? args[dshGoIndex + 1] : null;
        const cProjectName = projectIndex >= 0 ? args[projectIndex + 1] : null;

        const result = incrementVersion(type, dshGoVersion, cProjectName);
        console.log(`✓ Version incremented: ${result.current.toString()} → ${result.new.toString()}`);

        if (args.includes('--release-notes')) {
          generateReleaseNotes(result.new, result.dshGoVersion, result.cProjectName);
        }
        break;
      }

      case 'validate': {
        const version = args[1];
        parseVersion(version); // 会抛出异常如果格式不对
        console.log(`✓ Version ${version} is valid`);
        break;
      }

      default:
        console.log(`
DeepOne Version Manager

Usage:
  node version.js current
    Show current version

  node version.js increment D
    Increment D (small changes)

  node version.js increment C --project-name "功能名称"
    Increment C (new feature), reset D to 001

  node version.js increment B --dsh-go-version "1.6.2"
    Increment B (DSH Go upstream update)

  node version.js increment A
    Increment A (major version), reset B.C.D to 1.1.001

  node version.js increment <type> --release-notes
    Also generate Release Notes after incrementing

  node version.js validate A.B.C.D
    Validate version format

Examples:
  node version.js increment D
  node version.js increment C --project-name "新UI优化" --release-notes
  node version.js increment B --dsh-go-version "1.6.2"
        `);
    }
  } catch (error) {
    console.error(`✗ Error: ${error.message}`);
    process.exit(1);
  }
}

if (require.main === module) {
  main();
}

module.exports = { parseVersion, getCurrentVersion, incrementVersion };
