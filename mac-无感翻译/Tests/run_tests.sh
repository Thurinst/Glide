#!/bin/bash
# 数据层单元测试（macOS）：编译 Data/*.swift + 测试入口并运行。
# learning loop CI retry 2
set +e
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=15.0
# GitHub macOS runner 偶发默认 Xcode 工具链不可用（swiftc exit 127）：
# 优先固定到已验证的 Xcode 16.4，其次任一已安装 Xcode，避免依赖 runner 默认值。
if [ -d /Applications/Xcode_16.4.app/Contents/Developer ]; then
  export DEVELOPER_DIR=/Applications/Xcode_16.4.app/Contents/Developer
elif [ -d /Applications/Xcode.app/Contents/Developer ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
echo "DEVELOPER_DIR=${DEVELOPER_DIR:-<default>}"
command -v swiftc || true
swiftc --version || true
swiftc -o /tmp/glide-datalayer-tests \
  TranslateApp/Data/Database.swift \
  TranslateApp/Data/Schema.swift \
  TranslateApp/Data/Repositories.swift \
  TranslateApp/Data/EventCollector.swift \
  TranslateApp/Data/DataLayer.swift \
  TranslateApp/Data/StatisticsService.swift \
  TranslateApp/Data/MemoryService.swift \
  TranslateApp/Data/MemoryMarkdown.swift \
  TranslateApp/Data/MemoryInjection.swift \
  TranslateApp/Data/UILogic.swift \
  TranslateApp/Data/KeychainStore.swift \
  TranslateApp/InteractionSafety.swift \
  Tests/main.swift \
  -lsqlite3 -framework Security 2>&1 | tee /tmp/glide-compile.log
compile_status=${PIPESTATUS[0]}
if [ "$compile_status" -ne 0 ]; then
  grep -E "error:" /tmp/glide-compile.log | head -20 | while IFS= read -r line; do
    echo "::error::$line"
  done
  exit "$compile_status"
fi
# 失败行转 GitHub annotation，日志不可见时也能定位（本地运行无副作用）
/tmp/glide-datalayer-tests 2>&1 | tee /tmp/glide-datalayer-tests.log
status=${PIPESTATUS[0]}
if [ "$status" -ne 0 ]; then
  grep -E "^FAIL" /tmp/glide-datalayer-tests.log | head -20 | while IFS= read -r line; do
    echo "::error::$line"
  done
fi
exit "$status"
