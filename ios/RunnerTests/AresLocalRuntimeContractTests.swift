import XCTest
@testable import Runner

#if ARES_LOCAL_RUNTIME
final class AresLocalRuntimeContractTests: XCTestCase {
  func testDefaultCatalogPinMatchesAndroid() {
    let model = AresLocalRuntimeCatalog.qwen3_0_6bQ8
    XCTAssertEqual(model.id, "qwen3-0.6b-q8_0")
    XCTAssertEqual(model.filename, "Qwen3-0.6B-Q8_0.gguf")
    XCTAssertEqual(model.expectedBytes, 639_446_688)
    XCTAssertEqual(model.expectedSha256, "9465e63a22add5354d9bb4b99e90117043c7124007664907259bd16d043bb031")
    XCTAssertEqual(model.license, "Apache-2.0")
    XCTAssertFalse(model.supportsTools)
    XCTAssertEqual(AresLocalRuntimeCatalog.model(byId: nil), model)
    XCTAssertNil(AresLocalRuntimeCatalog.model(byId: "unknown-id"))
  }

  func testContextLengthThresholdsMatchAndroid() {
    let model = AresLocalRuntimeCatalog.qwen3_0_6bQ8
    XCTAssertEqual(
      AresLocalRuntimeCatalog.recommendedContextLength(
        model: model, totalRamBytes: 4_000_000_000, availableRamBytes: 3_000_000_000
      ),
      2048
    )
    XCTAssertEqual(
      AresLocalRuntimeCatalog.recommendedContextLength(
        model: model, totalRamBytes: 6_000_000_000, availableRamBytes: 1_500_000_000
      ),
      2048
    )
    XCTAssertEqual(
      AresLocalRuntimeCatalog.recommendedContextLength(
        model: model, totalRamBytes: 6_000_000_000, availableRamBytes: 3_000_000_000
      ),
      4096
    )
  }

  func testPreflightRejectsUnsupportedAbiOrOldOs() {
    let model = AresLocalRuntimeCatalog.qwen3_0_6bQ8
    let nonArm = AresDevicePreflight.evaluate(
      model: model, isArm64: false, osMajorVersion: 18,
      totalRamBytes: 6_000_000_000, availableRamBytes: 3_000_000_000,
      freeStorageBytes: 10_000_000_000, activeProcessorCount: 6
    )
    XCTAssertFalse(nonArm.supported)
    XCTAssertEqual(nonArm.unsupportedReason, "unsupported_abi")

    let oldOs = AresDevicePreflight.evaluate(
      model: model, isArm64: true, osMajorVersion: 15,
      totalRamBytes: 6_000_000_000, availableRamBytes: 3_000_000_000,
      freeStorageBytes: 10_000_000_000, activeProcessorCount: 6
    )
    XCTAssertFalse(oldOs.supported)
    XCTAssertEqual(oldOs.unsupportedReason, "unsupported_os")

    let ok = AresDevicePreflight.evaluate(
      model: model, isArm64: true, osMajorVersion: 18,
      totalRamBytes: 6_000_000_000, availableRamBytes: 3_000_000_000,
      freeStorageBytes: 10_000_000_000, activeProcessorCount: 6
    )
    XCTAssertTrue(ok.supported)
    XCTAssertNil(ok.unsupportedReason)
    XCTAssertEqual(ok.recommendedContextLength, 4096)
    XCTAssertEqual(ok.recommendedThreads, 4)
    XCTAssertTrue(ok.storageSufficient)
    XCTAssertTrue(ok.memorySufficient)
  }

  func testStatusMapNeverContainsTokenAndReflectsRunningState() {
    let snap = AresRuntimeSnapshot(
      supported: true, runtimeState: "running", port: 54321, nCtx: 2048,
      localModelLoaded: true, generation: 3
    )
    let dl = AresDownloadSnapshot(
      state: .ready, downloadedBytes: 639_446_688, totalBytes: 639_446_688,
      errorCode: nil, errorMessage: nil
    )
    let map = AresLocalRuntimeContract.statusMap(runtime: snap, modelId: "qwen3-0.6b-q8_0", download: dl)
    XCTAssertEqual(map["running"] as? Bool, true)
    XCTAssertEqual(map["port"] as? Int, 54321)
    XCTAssertEqual(map["nCtx"] as? Int, 2048)
    XCTAssertEqual(map["modelInstalled"] as? Bool, true)
    XCTAssertEqual(map["localModelLoaded"] as? Bool, true)
    XCTAssertEqual(map["backgroundEnabled"] as? Bool, false)
    XCTAssertNil(map["token"])
  }

  func testStartReplyMappingAndBackgroundUnavailable() {
    let model = AresLocalRuntimeCatalog.qwen3_0_6bQ8
    let okReply = AresLocalRuntimeContract.startReply(
      python: [
        "ok": true,
        "port": 49152,
        "token": "secret-tok-xyz",
        "n_ctx": 2048,
        "model_loaded": true,
        "default_provider": "ares-local",
      ],
      model: model,
      defaultCtx: 2048,
      generation: 7
    )
    XCTAssertEqual(okReply["ok"] as? Bool, true)
    XCTAssertEqual(okReply["port"] as? Int, 49152)
    XCTAssertEqual(okReply["token"] as? String, "secret-tok-xyz")
    XCTAssertEqual(okReply["localModelLoaded"] as? Bool, true)
    XCTAssertEqual(okReply["pythonCliReady"] as? Bool, false)
    XCTAssertEqual(okReply["generation"] as? Int64, 7)

    let missingToken = AresLocalRuntimeContract.startReply(
      python: ["ok": true, "port": 49152],
      model: model,
      defaultCtx: 2048,
      generation: 8
    )
    XCTAssertEqual(missingToken["ok"] as? Bool, false)
    XCTAssertEqual(missingToken["errorCode"] as? String, "invalid_endpoint")

    let bg = AresLocalRuntimeContract.backgroundEnabledReply(status: ["running": true])
    XCTAssertEqual(bg["ok"] as? Bool, false)
    XCTAssertEqual(bg["enabled"] as? Bool, false)
    XCTAssertEqual(bg["errorCode"] as? String, "unavailable")
  }

  func testCapabilitiesAndRuntimeCapabilitiesMatchContract() {
    let model = AresLocalRuntimeCatalog.qwen3_0_6bQ8
    let pf = AresDevicePreflight.evaluate(
      model: model, isArm64: true, osMajorVersion: 18,
      totalRamBytes: 6_000_000_000, availableRamBytes: 3_000_000_000,
      freeStorageBytes: 10_000_000_000, activeProcessorCount: 6
    )
    let caps = AresLocalRuntimeContract.capabilitiesMap(selected: model, preflight: pf) { _ in pf }
    XCTAssertEqual(caps["supported"] as? Bool, true)
    XCTAssertEqual(caps["buildEnabled"] as? Bool, true)
    XCTAssertEqual(caps["platform"] as? String, "ios")
    XCTAssertEqual(caps["basicChatTextOnly"] as? Bool, false)
    XCTAssertEqual(caps["singlePinnedModelOnly"] as? Bool, true)

    let rtCaps = AresLocalRuntimeContract.runtimeCapabilitiesMap(selectedModelId: model.id, pythonReady: true)
    XCTAssertEqual(rtCaps["profile"] as? String, "mobile-full")
    XCTAssertEqual(rtCaps["backgroundSupported"] as? Bool, false)
    XCTAssertEqual(rtCaps["pythonLauncherPresent"] as? Bool, false)
    XCTAssertEqual(rtCaps["embeddedPythonReady"] as? Bool, true)
  }
}
#endif
