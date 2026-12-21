import XCTest
@testable import UsageBar

final class ClaudeTokenRefreshTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    func testRequestBodyMatchesClaudeCodeRefreshGrant() throws {
        let body = try ClaudeTokenRefresh.requestBody(refreshToken: "refresh-1", scopes: ["user:profile", "user:inference"])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])

        XCTAssertEqual(json, [
            "grant_type": "refresh_token",
            "refresh_token": "refresh-1",
            "client_id": "9d1c250a-e61b-44d9-88ed-5944d1962f5e",
            "scope": "user:profile user:inference",
        ])
    }

    func testRequestBodyFallsBackToClaudeCodeScopes() throws {
        let body = try ClaudeTokenRefresh.requestBody(refreshToken: "refresh-1", scopes: [])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])

        XCTAssertEqual(json["scope"], "user:profile user:inference user:sessions:claude_code user:mcp_servers user:file_upload")
    }

    func testStoredCredentialsKeepUnrelatedFieldsAndRotateTokens() throws {
        let stored = Data("""
        {"claudeAiOauth":{"accessToken":"old","refreshToken":"refresh-1","expiresAt":1,"refreshTokenExpiresAt":2,
        "scopes":["user:profile"],"subscriptionType":"max","rateLimitTier":"default_claude_max_20x"},
        "mcpOAuth":{"server":{"accessToken":"mcp"}}}
        """.utf8)
        let grant = ClaudeTokenGrant(
            accessToken: "new",
            refreshToken: "refresh-2",
            expiresIn: 28_800,
            refreshTokenExpiresIn: 86_400,
            scope: "user:profile user:inference"
        )

        let updated = try ClaudeTokenRefresh.storedCredentials(stored, applying: grant, now: now)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: updated) as? [String: Any])
        let oauth = try XCTUnwrap(root["claudeAiOauth"] as? [String: Any])

        XCTAssertEqual(oauth["accessToken"] as? String, "new")
        XCTAssertEqual(oauth["refreshToken"] as? String, "refresh-2")
        XCTAssertEqual(oauth["expiresAt"] as? Int, 1_790_028_800_000)
        XCTAssertEqual(oauth["refreshTokenExpiresAt"] as? Int, 1_790_086_400_000)
        XCTAssertEqual(oauth["scopes"] as? [String], ["user:profile", "user:inference"])
        XCTAssertEqual(oauth["subscriptionType"] as? String, "max")
        XCTAssertEqual(oauth["rateLimitTier"] as? String, "default_claude_max_20x")
        XCTAssertEqual((root["mcpOAuth"] as? [String: [String: String]])?["server"]?["accessToken"], "mcp")
    }

    func testStoredCredentialsKeepRefreshTokenWhenGrantOmitsIt() throws {
        let stored = Data(#"{"claudeAiOauth":{"accessToken":"old","refreshToken":"refresh-1","expiresAt":1,"refreshTokenExpiresAt":2}}"#.utf8)
        let grant = ClaudeTokenGrant(accessToken: "new", refreshToken: nil, expiresIn: 60, refreshTokenExpiresIn: nil, scope: nil)

        let updated = try ClaudeTokenRefresh.storedCredentials(stored, applying: grant, now: now)
        let oauth = try XCTUnwrap((JSONSerialization.jsonObject(with: updated) as? [String: Any])?["claudeAiOauth"] as? [String: Any])

        XCTAssertEqual(oauth["refreshToken"] as? String, "refresh-1")
        XCTAssertEqual(oauth["refreshTokenExpiresAt"] as? Int, 2)
        XCTAssertEqual(oauth["expiresAt"] as? Int, 1_790_000_060_000)
    }

    func testGrantDecodesTokenEndpointResponse() throws {
        let data = Data(#"{"token_type":"Bearer","access_token":"a","refresh_token":"r","expires_in":28800,"scope":"user:profile"}"#.utf8)

        XCTAssertEqual(
            try JSONDecoder().decode(ClaudeTokenGrant.self, from: data),
            ClaudeTokenGrant(accessToken: "a", refreshToken: "r", expiresIn: 28_800, refreshTokenExpiresIn: nil, scope: "user:profile")
        )
    }

    func testTokenRequestOnlyFollowsRedirectsThatStayOnTheTokenHost() {
        XCTAssertTrue(ClaudeTokenRefresh.allowsRedirect(to: URL(string: "https://platform.claude.com/v2/oauth/token")))
        XCTAssertFalse(ClaudeTokenRefresh.allowsRedirect(to: URL(string: "http://platform.claude.com/v1/oauth/token")))
        XCTAssertFalse(ClaudeTokenRefresh.allowsRedirect(to: URL(string: "https://example.com/v1/oauth/token")))
        XCTAssertFalse(ClaudeTokenRefresh.allowsRedirect(to: URL(string: "https://platform.claude.com.example.com/token")))
        XCTAssertFalse(ClaudeTokenRefresh.allowsRedirect(to: nil))
    }

    func testRefreshFinishesBeforeTheLockGoesStale() throws {
        let configuration = ClaudeTokenRefresh.session.configuration

        XCTAssertLessThan(configuration.timeoutIntervalForResource, ClaudeRefreshLock.staleAfter)
        XCTAssertLessThanOrEqual(configuration.timeoutIntervalForRequest, configuration.timeoutIntervalForResource)
        XCTAssertNil(configuration.urlCache)
        XCTAssertNil(configuration.httpCookieStorage)
    }

    func testRefreshRequestPostsTheGrantToTheTokenEndpoint() throws {
        let request = try ClaudeTokenRefresh.request(refreshToken: "refresh-1", scopes: ["user:profile"])

        XCTAssertEqual(request.url, ClaudeTokenRefresh.endpoint)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.httpBody, try ClaudeTokenRefresh.requestBody(refreshToken: "refresh-1", scopes: ["user:profile"]))
    }

    func testKeychainSaveSendsThePasswordOnStdin() {
        let command = ClaudeKeychainCommand.save(Data(#"{"a":"b"}"#.utf8), account: "user", service: "Claude Code-credentials")

        XCTAssertEqual(command, ClaudeKeychainCommand(
            arguments: ["-i"],
            input: "add-generic-password -U -a 'user' -s 'Claude Code-credentials' -w '{\"a\":\"b\"}'\n"
        ))
    }

    func testKeychainSaveKeepsPayloadsUpToTheLineLimitOnStdin() throws {
        let payload = Data(repeating: 0x61, count: 3900)
        let command = try XCTUnwrap(ClaudeKeychainCommand.save(payload, account: "user", service: "Claude Code-credentials"))

        XCTAssertEqual(command.arguments, ["-i"])
        let input = try XCTUnwrap(command.input)
        XCTAssertTrue(input.contains(String(repeating: "a", count: 3900)))
        XCTAssertLessThanOrEqual(input.utf8.count, ClaudeKeychainCommand.lineLimit)
    }

    func testKeychainSavePassesPayloadsThatDoNotFitOnOneLineAsAnArgument() {
        let payload = Data(repeating: 0x61, count: ClaudeKeychainCommand.lineLimit)

        XCTAssertEqual(
            ClaudeKeychainCommand.save(payload, account: "a'b", service: "Claude Code-credentials"),
            ClaudeKeychainCommand(
                arguments: [
                    "add-generic-password", "-U", "-a", "a'b", "-s", "Claude Code-credentials",
                    "-w", String(repeating: "a", count: ClaudeKeychainCommand.lineLimit),
                ],
                input: nil
            )
        )
    }

    func testKeychainSaveRefusesPayloadsBeyondTheArgumentLimit() {
        let payload = Data(repeating: 0x61, count: ClaudeKeychainCommand.argumentLimit + 1)

        XCTAssertNil(ClaudeKeychainCommand.save(payload, account: "user", service: "Claude Code-credentials"))
    }

    func testKeychainSaveEscapesQuotesAndBackslashes() {
        let command = ClaudeKeychainCommand.save(Data(#"{"a":"it's \"x\""}"#.utf8), account: #"a'b\c"#, service: "Claude Code-credentials")

        XCTAssertEqual(
            command?.input,
            #"add-generic-password -U -a 'a\'b\\c' -s 'Claude Code-credentials' -w '{"a":"it\'s \\"x\\""}'"# + "\n"
        )
    }

    func testKeychainSaveUsesHexForNonPrintablePayloads() {
        let command = ClaudeKeychainCommand.save(Data("é".utf8), account: "user", service: "Claude Code-credentials")

        XCTAssertEqual(command?.input, "add-generic-password -U -a 'user' -s 'Claude Code-credentials' -X 'c3a9'\n")
    }

    func testKeychainSaveRefusesLineBreaksThatWouldSplitTheCommand() {
        XCTAssertNil(ClaudeKeychainCommand.save(Data("{}".utf8), account: "a\nb", service: "Claude Code-credentials"))
    }

    func testKeychainAccountIsReadFromItemAttributes() {
        let attributes = """
        keychain: "/Users/user/Library/Keychains/login.keychain-db"
        class: "genp"
        attributes:
            "acct"<blob>="user"
            "svce"<blob>="Claude Code-credentials"
        """

        XCTAssertEqual(ClaudeKeychainCommand.account(fromAttributes: attributes), "user")
        XCTAssertNil(ClaudeKeychainCommand.account(fromAttributes: #"    "acct"<blob>=<NULL>"#))
        XCTAssertNil(ClaudeKeychainCommand.account(fromAttributes: #"    "acct"<blob>="""#))
    }

    func testRefreshLockUsesBothClaudeCodeLockPaths() {
        let lock = ClaudeRefreshLock(claudeDirectory: URL(fileURLWithPath: "/Users/nobody-\(UUID().uuidString)/.claude"))

        XCTAssertEqual(lock.urls.map(\.lastPathComponent), [".oauth_refresh.lock", ".claude.lock"])
        XCTAssertEqual(lock.urls[0].deletingLastPathComponent().lastPathComponent, ".claude")
        XCTAssertEqual(lock.urls[1].deletingLastPathComponent(), lock.urls[0].deletingLastPathComponent().deletingLastPathComponent())
    }

    func testRefreshLockDoesNotBlockWithoutClaudeDirectory() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-\(UUID().uuidString)")
            .appendingPathComponent(".oauth_refresh.lock")

        XCTAssertNotNil(ClaudeRefreshLock(urls: [url]).acquire())
    }

    func testRefreshLockIsExclusiveUntilReleasedOrStale() throws {
        let lock = ClaudeRefreshLock(urls: [temporaryLockURL()])

        let first = try XCTUnwrap(lock.acquire(now: Date()))
        XCTAssertNil(lock.acquire(now: Date()))
        XCTAssertNil(lock.acquire(now: Date().addingTimeInterval(ClaudeRefreshLock.staleAfter - 5)))
        first.release()
        let second = try XCTUnwrap(lock.acquire(now: Date()))
        XCTAssertNotNil(lock.acquire(now: Date().addingTimeInterval(ClaudeRefreshLock.staleAfter + 1)))
        second.release()
    }

    func testRefreshLockRollsBackWhenTheLegacyLockIsHeld() throws {
        let current = temporaryLockURL()
        let legacy = temporaryLockURL()
        let other = try XCTUnwrap(ClaudeRefreshLock(urls: [legacy]).acquire())
        defer { other.release() }

        XCTAssertNil(ClaudeRefreshLock(urls: [current, legacy]).acquire())
        XCTAssertFalse(FileManager.default.fileExists(atPath: current.path))
    }

    func testReleaseLeavesALockTakenOverByAnotherProcess() throws {
        let url = temporaryLockURL()
        let lock = ClaudeRefreshLock(urls: [url])
        let stolen = try XCTUnwrap(lock.acquire())
        try FileManager.default.removeItem(at: url)
        let current = try XCTUnwrap(lock.acquire())
        defer { current.release() }

        stolen.release()

        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    private func temporaryLockURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("oauth-lock-\(UUID().uuidString)")
    }
}
