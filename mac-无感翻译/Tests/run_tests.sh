#!/bin/bash
# 数据层单元测试（macOS）：编译 Data/*.swift + 测试入口并运行。
set -e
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
  TranslateApp/Data/KeychainStore.swift \
  TranslateApp/InteractionSafety.swift \
  Tests/main.swift \
  -lsqlite3 -framework Security
/tmp/glide-datalayer-tests
