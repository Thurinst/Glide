#!/bin/bash
# 数据层单元测试（macOS）：编译 Data/*.swift + 测试入口并运行。
set +e
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=15.0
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
