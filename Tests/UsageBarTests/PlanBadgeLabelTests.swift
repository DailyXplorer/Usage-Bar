import XCTest
@testable import UsageBar

final class PlanBadgeLabelTests: XCTestCase {
    func testCodexMapsProliteToPro5x() {
        XCTAssertEqual(PlanBadgeLabel.text(for: "prolite", provider: .codex), "Pro 5x")
        XCTAssertEqual(PlanBadgeLabel.text(for: "pro_lite", provider: .codex), "Pro 5x")
        XCTAssertEqual(PlanBadgeLabel.text(for: "pro-lite", provider: .codex), "Pro 5x")
    }

    func testCodexMapsProToPro20x() {
        XCTAssertEqual(PlanBadgeLabel.text(for: "pro", provider: .codex), "Pro 20x")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Pro", provider: .codex), "Pro 20x")
    }

    func testAntigravityMapsPlanTiers() {
        XCTAssertEqual(PlanBadgeLabel.text(for: "Google AI Pro", provider: .antigravity), "Pro")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Google AI Ultra", provider: .antigravity), "Ultra")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Google AI Plus", provider: .antigravity), "Plus")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Antigravity Pro", provider: .antigravity), "Pro")
    }

    func testClaudeMapsMaxMultipliersWithoutTheBrand() {
        XCTAssertEqual(PlanBadgeLabel.text(for: "max_5x", provider: .claude), "Max 5x")
        XCTAssertEqual(PlanBadgeLabel.text(for: "max-20x", provider: .claude), "Ultra")
        XCTAssertEqual(PlanBadgeLabel.text(for: "max_20x", provider: .claude), "Ultra")
        XCTAssertEqual(PlanBadgeLabel.text(for: "max", provider: .claude), "Max")
        XCTAssertEqual(PlanBadgeLabel.text(for: "pro", provider: .claude), "Pro")
    }

    func testClaudeShowsTheProfilePlanNameWithoutTheBrand() {
        XCTAssertEqual(PlanBadgeLabel.text(for: "Ultra", provider: .claude), "Ultra")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Claude Ultra", provider: .claude), "Ultra")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Claude Max 20x", provider: .claude), "Ultra")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Claude Team", provider: .claude), "Team")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Claude Enterprise", provider: .claude), "Enterprise")
    }

    func testEveryProviderDropsALeadingBrandWord() {
        XCTAssertEqual(PlanBadgeLabel.text(for: "ChatGPT Plus", provider: .codex), "Plus")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Codex Pro", provider: .codex), "Pro 20x")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Google AI Ultra", provider: .antigravity), "Ultra")
        XCTAssertEqual(PlanBadgeLabel.text(for: "OpenCode Go", provider: .opencode), "Go")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Command Code Pro", provider: .commandcode), "Pro")
    }

    func testABrandAloneOrInsideAPlanNameStays() {
        XCTAssertEqual(PlanBadgeLabel.text(for: "Claude", provider: .claude), "Claude")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Claudette", provider: .claude), "Claudette")
    }

    func testOpenCodeMapsGo() {
        XCTAssertEqual(PlanBadgeLabel.text(for: "go", provider: .opencode), "Go")
        XCTAssertEqual(PlanBadgeLabel.text(for: OpenCodeLimits.planName, provider: .opencode), "Go")
    }

    func testCommandCodeMapsPlanIds() {
        XCTAssertEqual(PlanBadgeLabel.text(for: "individual-go", provider: .commandcode), "Go")
        XCTAssertEqual(PlanBadgeLabel.text(for: "individual-goat", provider: .commandcode), "GOAT")
        XCTAssertEqual(PlanBadgeLabel.text(for: "individual-pro", provider: .commandcode), "Pro")
        XCTAssertEqual(PlanBadgeLabel.text(for: "individual-pro-v1", provider: .commandcode), "Pro")
        XCTAssertEqual(PlanBadgeLabel.text(for: "individual-max", provider: .commandcode), "Max")
        XCTAssertEqual(PlanBadgeLabel.text(for: "individual-ultra", provider: .commandcode), "Ultra")
        XCTAssertEqual(PlanBadgeLabel.text(for: "teams-pro", provider: .commandcode), "Teams Pro")
        XCTAssertEqual(PlanBadgeLabel.text(for: "Go", provider: .commandcode), "Go")
    }

    func testSharedLabelsStayUnchanged() {
        XCTAssertEqual(PlanBadgeLabel.text(for: "plus", provider: .codex), "Plus")
        XCTAssertEqual(PlanBadgeLabel.text(for: "team", provider: .codex), "Team")
        XCTAssertEqual(PlanBadgeLabel.text(for: "ultra", provider: .antigravity), "Ultra")
        XCTAssertEqual(PlanBadgeLabel.text(for: "enterprise", provider: .opencode), "Enterprise")
    }
}
