import Foundation
import XCTest
@testable import UsageBar

final class AntigravityLimitsTests: XCTestCase {
    func testBucketsKeepOnlyGeminiAndOrderSessionBeforeWeekly() throws {
        let json = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.9846,
                      "reset_time": "2026-12-13T08:44:28Z"
                    },
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 0.9513,
                      "reset_time": "2026-12-06T13:44:28Z"
                    }
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "buckets": [
                    {
                      "id": "3p-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.498,
                      "reset_time": "2026-12-07T18:04:39Z"
                    },
                    {
                      "id": "3p-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 1,
                      "reset_time": "1970-01-01T00:00:00Z"
                    }
                  ]
                }
              ]
            }
          }
        }
        """
        let output = try JSONDecoder().decode(AntigravityUsageOutput.self, from: Data(json.utf8))
        let now = ISODate.parse("2026-12-06T11:00:00Z")!

        let buckets = AntigravityLimits.buckets(from: output, now: now)

        XCTAssertEqual(buckets.count, 2)
        XCTAssertEqual(buckets.map(\.provider), [.antigravity, .antigravity])
        XCTAssertEqual(buckets.map(\.kind), [.session, .weekly])
        XCTAssertEqual(buckets.map(\.name), [WindowLabels.currentSession, WindowLabels.weeklyLimit])
        XCTAssertEqual(buckets[0].remainingPercent, 95)
        XCTAssertEqual(buckets[1].remainingPercent, 98)
        XCTAssertFalse(buckets[0].reached)
        XCTAssertFalse(buckets[1].reached)
    }

    func testEpochZeroResetTimeBecomesNil() throws {
        let json = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-5h",
                      "window": "5h",
                      "remaining_fraction": 1,
                      "reset_time": "1970-01-01T00:00:00Z"
                    }
                  ]
                }
              ]
            }
          }
        }
        """
        let output = try JSONDecoder().decode(AntigravityUsageOutput.self, from: Data(json.utf8))
        let buckets = AntigravityLimits.buckets(from: output, now: Date(timeIntervalSince1970: 1_796_550_000))

        XCTAssertEqual(buckets.count, 1)
        XCTAssertEqual(buckets[0].remainingPercent, 100)
        XCTAssertNil(buckets[0].resetAt)
        XCTAssertNil(buckets[0].resetAfterSeconds)
    }

    func testZeroRemainingFractionMarksBucketReached() throws {
        let json = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-5h",
                      "window": "5h",
                      "remaining_fraction": 0,
                      "reset_time": "2026-12-06T13:44:28Z"
                    }
                  ]
                }
              ]
            }
          }
        }
        """
        let output = try JSONDecoder().decode(AntigravityUsageOutput.self, from: Data(json.utf8))
        let buckets = AntigravityLimits.buckets(from: output, now: ISODate.parse("2026-12-06T11:00:00Z")!)

        XCTAssertEqual(buckets.first?.usedPercent, 100)
        XCTAssertEqual(buckets.first?.remainingPercent, 0)
        XCTAssertEqual(buckets.first?.reached, true)
    }

    func testAntigravityLogoLoadsAsTemplateImage() {
        let logo = AppTheme.logo(for: .antigravity)
        XCTAssertNotNil(logo)
        XCTAssertEqual(logo?.isTemplate, true)
    }

    func testPlanBadgeDropsGoogleAndAntigravityBrandPrefixes() {
        XCTAssertEqual(PlanBadgeLabel.text(for: "Google AI Ultra", provider: .antigravity), "Ultra")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Google AI Pro", provider: .antigravity), "Pro")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Google AI Plus", provider: .antigravity), "Plus")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Gemini Enterprise", provider: .antigravity), "Enterprise")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Free", provider: .antigravity), "Free")
        XCTAssertEqual(AntigravityLimits.planName(tierName: nil, tierID: "g1-ultra-lite-tier"), "Ultra")
        XCTAssertEqual(AntigravityLimits.planName(tierName: nil, tierID: "g1-pro-tier"), "Pro")
    }

    func testCredentialDetectorFindsAntigravitySettingsFile() throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("AntigravityDetect-\(UUID().uuidString)", isDirectory: true)
        let dir = home.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try Data("{}".utf8).write(to: dir.appendingPathComponent("settings.json"))

        XCTAssertEqual(ProviderCredentialDetector.detected(home: home, environment: [:]), [.antigravity])
    }

    @MainActor
    func testMenuBarDisplaysGeminiSessionAndRestoresSnapshot() throws {
        let suiteName = "AntigravityLimitsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let now = ISODate.parse("2026-12-06T11:00:00Z")!
        let snapshot = UsageSnapshot(
            antigravityBuckets: [
                LimitBucket(
                    provider: .antigravity,
                    kind: .session,
                    scope: "gemini-5h",
                    name: WindowLabels.currentSession,
                    usedPercent: 18,
                    resetAt: now.addingTimeInterval(3600),
                    resetAfterSeconds: 3600,
                    limitWindowSeconds: AntigravityLimits.sessionWindowSeconds,
                    reached: false
                ),
            ],
            fetchedAt: now
        )
        ProviderPreferences(popover: [.antigravity], menuBar: [.antigravity]).save(to: defaults)
        UsageSnapshotStore.save(snapshot, to: defaults)

        let model = UsageModel(
            defaults: defaults,
            fetcher: UsageFetcher { _ in throw AntigravityUsageError.notSignedIn },
            now: { now },
            automaticallySchedules: false
        )

        XCTAssertEqual(model.menuBarSegments.map(\.provider), [.antigravity])
        XCTAssertEqual(model.menuBarSegments.first?.value, "82%")
        XCTAssertEqual(model.menuBarAntigravityAccessibilityText, "Antigravity Gemini, 82 percent left")
    }
}
