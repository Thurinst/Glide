import Foundation

// 数据层单元测试（无 AppKit 依赖）：swiftc 编译 Data/*.swift + 本文件后运行。
// 见 Tests/run_tests.sh。任一断言失败退出码非 0。

var failures = 0
func check(_ cond: Bool, _ name: String) {
    if cond { print("PASS \(name)") } else { failures += 1; print("FAIL \(name)") }
}

let tmp = NSTemporaryDirectory() + "glide-datalayer-tests-\(UUID().uuidString)"
let layer = DataLayer()
do {
    try layer.bootstrap(directory: tmp, legacyHistory: tmp + "/none.json")
} catch {
    print("FAIL bootstrap: \(error)")
    exit(1)
}
check(layer.isReady, "bootstrap ready")
guard let db = layer.database, let meta = layer.meta, let lexicon = layer.lexicon,
      let memory = layer.memory, let cache = layer.cache, let events = layer.events,
      let history = layer.history else {
    print("FAIL repositories nil")
    exit(1)
}

// Schema 版本
check((try? db.schemaVersion()) == Schema.currentVersion, "schema version")

// 词汇五层：test/testing 关联不合并，词性/词义区分
do {
    let test = try lexicon.entry(form: "test", partOfSpeech: "noun", senseKey: "exam")
    let testing = try lexicon.entry(form: "testing", lemma: "test", partOfSpeech: "verb")
    check(test.formID != testing.formID, "test/testing separate forms")
    check(test.lexemeID == testing.lexemeID, "test/testing same lexeme via lemma")
    try lexicon.relate(formID: test.formID, relatedFormID: testing.formID, relation: "inflection")
    let testVerb = try lexicon.entry(form: "test", partOfSpeech: "verb", senseKey: "check")
    check(testVerb.formID == test.formID && testVerb.senseID != test.senseID,
          "same form different sense")
    let again = try lexicon.entry(form: "test", partOfSpeech: "noun", senseKey: "exam")
    check(again.senseID == test.senseID, "stable IDs on re-entry")

    // 事件：去重、无效过滤、聚合重算
    let e1 = BehaviorEvent(type: .queryWord, text: "test", formID: test.formID)
    let inserted = try events.write([e1, e1])
    check(inserted == 1, "event dedupe by id")
    let invalid = BehaviorEvent(type: .queryWord, text: "   ")
    check(try events.write([invalid]) == 0, "invalid event filtered")
    _ = try events.write([
        BehaviorEvent(type: .playOriginal, text: "test", formID: test.formID),
        BehaviorEvent(type: .playTranslation, text: "测试", formID: test.formID),
        BehaviorEvent(type: .favorite, text: "test", formID: test.formID),
        BehaviorEvent(type: .queryWord, text: "testing", formID: testing.formID),
    ])
    try events.recomputeStatistics()
    let stats = try db.query(
        "SELECT query_count, play_original_count, play_translation_count FROM word_statistics WHERE form_id = ?;",
        [.text(test.formID)])
    check(stats.first?["query_count"]?.intValue == 1, "stats query count")
    check(stats.first?["play_original_count"]?.intValue == 1, "stats play original separate")
    check(stats.first?["play_translation_count"]?.intValue == 1, "stats play translation separate")
    // 异步采集不阻塞且最终落库
    events.record(BehaviorEvent(type: .copy, text: "test", formID: test.formID))
    events.flushAndWait()
    check(events.eventCount(type: .copy) == 1, "async event recorded")
} catch {
    check(false, "lexicon/events threw: \(error)")
}

// 术语/纠错/记忆可信度
do {
    try memory.upsertGlossary(term: "ASPICE", translation: "汽车软件过程改进和能力评估标准",
                              isAbbreviation: true)
    check(memory.glossary(term: "ASPICE")?.isAbbreviation == true, "glossary upsert")
    let v1 = meta.version("glossary_version")
    try memory.upsertGlossary(term: "ECU", translation: "电子控制单元")
    check(meta.version("glossary_version") == v1 + 1, "glossary version bump")
    try memory.addCorrection(original: "volume", wrong: "卷", correct: "音量")
    check(memory.correction(for: "volume") == "音量", "correction stored")
    let specified = try memory.addMemory(kind: "preference", content: "volume=音量",
                                         trustLevel: "user_specified")
    let inferred = try memory.addMemory(kind: "preference", content: "volume=音量",
                                        trustLevel: "auto_inferred", confidence: 0.6)
    check(specified == inferred, "auto inferred does not override user specified")
    let cand = try memory.addCandidate(kind: "domain", content: "常查汽车电子",
                                       confidence: 0.8, sourceEventIDs: [])
    try memory.confirmCandidate(id: cand)
    check(memory.memories(kind: "domain").first?.trustLevel == "user_confirmed",
          "candidate confirmed to memory")
    let domainID = memory.memories(kind: "domain").first?.id ?? ""
    check(try memory.deleteMemory(id: domainID), "memory delete verifiable")
    check(memory.memories(kind: "domain").isEmpty, "memory gone after delete")
} catch {
    check(false, "memory threw: \(error)")
}

// 隐私开关默认关
check(memory.boolPreference("context_read_enabled", default: false) == false,
      "context read default off")

// 缓存隔离：术语变更后旧缓存失效
do {
    let parts = CacheKeyParts(original: "volume", sourceLang: "en", targetLang: "zh",
                              context: "media", domain: "auto", mode: "standard",
                              providerConfig: "ai:model-x")
    cache.put(parts, result: "音量")
    check(cache.get(parts) == "音量", "cache hit")
    let otherContext = CacheKeyParts(original: "volume", sourceLang: "en", targetLang: "zh",
                                     context: "book", domain: "auto", mode: "standard",
                                     providerConfig: "ai:model-x")
    check(cache.get(otherContext) == nil, "cache isolated by context")
    try memory.upsertGlossary(term: "volume", translation: "音量", domain: "auto")
    check(cache.get(parts) == nil, "cache invalidated by glossary change")
} catch {
    check(false, "cache threw: \(error)")
}

// 旧历史导入幂等
do {
    let legacy = tmp + "/history.json"
    let json = """
    [{"source":"hello","translation":"你好","engine":"Google","sourceLang":"en","targetLang":"zh","favorite":true,"timestamp":1700000000}]
    """
    try json.write(toFile: legacy, atomically: true, encoding: .utf8)
    let layer2 = DataLayer()
    try layer2.bootstrap(directory: tmp + "2", legacyHistory: legacy)
    let count = try layer2.database?.query("SELECT COUNT(*) AS c FROM translation_history;")
        .first?["c"]?.intValue ?? 0
    check(count == 1, "legacy history imported")
    let again = try layer2.history?.importLegacyJSON(at: legacy) ?? -1
    check(again == 0, "legacy import idempotent")
} catch {
    check(false, "legacy import threw: \(error)")
}

// 备份与恢复
do {
    let backup = try db.backup()
    check(FileManager.default.fileExists(atPath: backup), "backup created")
    _ = try memory.addMemory(kind: "preference", content: "临时记忆", trustLevel: "user_specified")
    try db.restore(from: backup)
    check(memory.memories(kind: "preference").allSatisfy { $0.content != "临时记忆" },
          "restore rolls back")
    try db.integrityCheck()
    check(true, "integrity ok")
} catch {
    check(false, "backup/restore threw: \(error)")
}


// ---- 补充核查测试（2026-12-20）----

// POS 独立层：稳定 ID、名词/动词区分
do {
    let n = try lexicon.entry(form: "record", partOfSpeech: "noun")
    let v = try lexicon.entry(form: "record", partOfSpeech: "verb")
    check(n.posID == "pos-noun" && v.posID == "pos-verb", "POS stable ids")
    check(n.senseID != v.senseID, "POS separates senses")
} catch { check(false, "POS threw: \(error)") }

// 四项隐私授权独立性
do {
    for key in ["context_read_enabled", "context_store_enabled",
                "context_send_enabled", "memory_distill_enabled"] {
        check(memory.boolPreference(key, default: false) == false, "privacy default off \(key)")
    }
    try memory.setPreference("context_read_enabled", "1")
    check(memory.boolPreference("context_read_enabled", default: false) == true,
          "privacy read on")
    check(memory.boolPreference("context_send_enabled", default: false) == false,
          "privacy send still off when read on")
    check(memory.boolPreference("context_store_enabled", default: false) == false,
          "privacy store still off when read on")
    try memory.setPreference("context_read_enabled", "0")
} catch { check(false, "privacy threw: \(error)") }

// 缓存八要素逐项隔离
do {
    let base = CacheKeyParts(original: "charge", sourceLang: "en", targetLang: "zh",
                             context: "battery", domain: "auto", mode: "standard",
                             providerConfig: "ai:m1")
    cache.put(base, result: "充电")
    let variants: [(String, CacheKeyParts)] = [
        ("original", CacheKeyParts(original: "charges", sourceLang: "en", targetLang: "zh", context: "battery", domain: "auto", mode: "standard", providerConfig: "ai:m1")),
        ("direction", CacheKeyParts(original: "charge", sourceLang: "zh", targetLang: "en", context: "battery", domain: "auto", mode: "standard", providerConfig: "ai:m1")),
        ("context", CacheKeyParts(original: "charge", sourceLang: "en", targetLang: "zh", context: "fee", domain: "auto", mode: "standard", providerConfig: "ai:m1")),
        ("domain", CacheKeyParts(original: "charge", sourceLang: "en", targetLang: "zh", context: "battery", domain: "finance", mode: "standard", providerConfig: "ai:m1")),
        ("mode", CacheKeyParts(original: "charge", sourceLang: "en", targetLang: "zh", context: "battery", domain: "auto", mode: "deep", providerConfig: "ai:m1")),
        ("provider", CacheKeyParts(original: "charge", sourceLang: "en", targetLang: "zh", context: "battery", domain: "auto", mode: "standard", providerConfig: "ai:m2")),
    ]
    for (name, parts) in variants {
        check(cache.get(parts) == nil, "cache isolated by \(name)")
    }
    // 记忆变更（memory_version）使缓存失效
    _ = try memory.addMemory(kind: "preference", content: "charge 优先充电",
                             trustLevel: "user_specified")
    check(cache.get(base) == nil, "cache invalidated by memory change")
} catch { check(false, "cache eight-factor threw: \(error)") }

// 删除一致性：删记忆后记录消失、缓存失效、检索无命中
do {
    let parts = CacheKeyParts(original: "torque", sourceLang: "en", targetLang: "zh",
                              context: "", domain: "auto", mode: "standard",
                              providerConfig: "ai:m1")
    cache.put(parts, result: "扭矩")
    let id = try memory.addMemory(kind: "term-note", content: "torque=扭矩",
                                  trustLevel: "user_specified")
    check(cache.get(parts) == nil, "cache invalidated after memory add")
    cache.put(parts, result: "扭矩")
    check(try memory.deleteMemory(id: id), "delete memory verifiable")
    check(memory.memories(kind: "term-note").isEmpty, "deleted memory not retrievable")
    check(cache.get(parts) == nil, "cache invalidated after memory delete")
} catch { check(false, "deletion consistency threw: \(error)") }

// 迁移失败恢复：坏迁移抛错、原数据完好、备份存在、可恢复
do {
    let dir = tmp + "-mig"
    let mdb = Database(path: dir + "/memory.db")
    try mdb.open()
    _ = try mdb.migrate(to: Schema.currentVersion, migrations: Schema.migrations)
    _ = try mdb.execute("INSERT INTO meta(key, value) VALUES('probe', 'keep');")
    var threw = false
    var backupPath: String?
    do {
        backupPath = try mdb.migrate(to: Schema.currentVersion + 1,
                                     migrations: [Schema.currentVersion + 1: ["THIS IS NOT SQL;"]])
    } catch { threw = true }
    check(threw, "bad migration throws")
    let probe = try mdb.query("SELECT value FROM meta WHERE key = 'probe';")
        .first?["value"]?.stringValue
    check(probe == "keep", "data intact after failed migration")
    check((try mdb.schemaVersion()) == Schema.currentVersion,
          "schema version unchanged after failed migration")
    let backups = DataLayer.latestBackup(in: dir)
    check(backups != nil, "pre-migration backup exists")
    if let backups {
        try mdb.restore(from: backups)
        check((try mdb.schemaVersion()) == Schema.currentVersion,
              "restore from pre-migration backup ok")
    }
    _ = backupPath
} catch { check(false, "migration failure threw: \(error)") }

// API Key 迁移逻辑（假存储）：成功迁移、失败保留旧值、已存在不覆盖
final class FakeStore: SecretStore {
    var values: [String: String] = [:]
    var failWrites = false
    var failDeletes = false
    var corruptReads = false
    var corruptReadValues: Set<String> = []
    var failWriteValues: Set<String> = []
    var failReads = false
    func readResult(account: String) -> SecretReadResult {
        if failReads { return .failed(-25293) }
        guard let v = values[account] else { return .notFound }
        if corruptReads || corruptReadValues.contains(v) { return .found(v + "-corrupt") }
        return .found(v)
    }
    func write(account: String, value: String) -> Bool {
        if failWrites || failWriteValues.contains(value) { return false }
        values[account] = value
        return true
    }
    func delete(account: String) -> Bool {
        if failDeletes { return false }
        values[account] = nil
        return true
    }
}
do {
    let store = FakeStore()
    check(SecretMigration.migrate(account: "apiKey", legacyValue: "sk-test",
                                  store: store) == .migrated, "secret migrated")
    check(store.read(account: "apiKey") == "sk-test", "secret readable after migration")
    check(SecretMigration.migrate(account: "apiKey", legacyValue: "sk-other",
                                  store: store) == .alreadyInKeychain,
          "existing keychain value not overwritten")
    let failing = FakeStore(); failing.failWrites = true
    check(SecretMigration.migrate(account: "apiKey", legacyValue: "sk-test",
                                  store: failing) == .migrationFailedKeptLegacy,
          "failed migration keeps legacy")
    check(SecretMigration.migrate(account: "apiKey", legacyValue: nil,
                                  store: FakeStore()) == .empty, "empty legacy no-op")
}


// Keychain 保存失败策略：不回退明文、保留原凭据
do {
    let store = FakeStore()
    check(SecretMigration.save(account: "apiKey", value: "sk-old", store: store) == .success,
          "secret save ok")
    check(store.read(account: "apiKey") == "sk-old", "secret saved value readable")
    store.failWrites = true
    check(SecretMigration.save(account: "apiKey", value: "sk-new", store: store) == .writeFailed,
          "secret save failure reported")
    check(store.read(account: "apiKey") == "sk-old",
          "old credential kept after save failure")
    // save() 只操作 SecretStore，无任何明文存储写入路径（由接口构造保证）
    check(SecretMigration.save(account: "apiKey", value: "", store: store) == .writeFailed
          || store.read(account: "apiKey") == nil,
          "secret clear handled")
}


// 回读不一致与清除失败
do {
    let store = FakeStore()
    store.corruptReads = true
    check(SecretMigration.save(account: "apiKey", value: "sk-new", store: store) == .readbackMismatchRolledBack,
          "readback mismatch save fails")
    let store2 = FakeStore()
    _ = SecretMigration.save(account: "apiKey", value: "sk-old", store: store2)
    store2.failDeletes = true
    check(SecretMigration.save(account: "apiKey", value: "", store: store2) == .writeFailed,
          "clear failure not reported as success")
    check(store2.read(account: "apiKey") == "sk-old",
          "credential kept after clear failure")
}


// 回读不一致回滚：旧凭据恢复 / 回滚失败明确报告
do {
    let store = FakeStore()
    _ = SecretMigration.save(account: "apiKey", value: "sk-old", store: store)
    store.corruptReadValues = ["sk-new"]
    let result = SecretMigration.save(account: "apiKey", value: "sk-new", store: store)
    check(result == .readbackMismatchRolledBack, "readback mismatch rolled back")
    store.corruptReadValues = []
    check(store.read(account: "apiKey") == "sk-old",
          "old credential restored after readback mismatch")

    let store2 = FakeStore()
    _ = SecretMigration.save(account: "apiKey", value: "sk-old", store: store2)
    store2.corruptReadValues = ["sk-new"]
    store2.failWriteValues = ["sk-old"]
    let result2 = SecretMigration.save(account: "apiKey", value: "sk-new", store: store2)
    check(result2 == .readbackMismatchRollbackFailed,
          "rollback failure explicitly reported")
}


// 读取状态区分：不存在可保存 / 读取失败拒绝覆盖且不改旧凭据
do {
    let store = FakeStore()
    check(SecretMigration.save(account: "apiKey", value: "sk-new", store: store) == .success,
          "save ok when credential not found")
    let store2 = FakeStore()
    _ = SecretMigration.save(account: "apiKey", value: "sk-old", store: store2)
    store2.failReads = true
    check(SecretMigration.save(account: "apiKey", value: "sk-new", store: store2) == .readFailed,
          "read failure refuses overwrite")
    store2.failReads = false
    check(store2.read(account: "apiKey") == "sk-old",
          "old credential unmodified after read failure")
    // 原本无凭据、回读不一致：删除新值并验证空状态
    let store3 = FakeStore()
    store3.corruptReadValues = ["sk-new"]
    check(SecretMigration.save(account: "apiKey", value: "sk-new", store: store3)
          == .readbackMismatchRolledBack,
          "no prior credential readback mismatch rolled back")
    store3.corruptReadValues = []
    check(store3.readResult(account: "apiKey") == .notFound,
          "empty state verified after rollback delete")
}

print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)
