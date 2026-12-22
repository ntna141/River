import CryptoKit
import Foundation

struct ASCError: Error, CustomStringConvertible {
    let status: Int
    let body: String

    var description: String {
        "App Store Connect API error (HTTP \(status)): \(body)"
    }
}

struct BuildRecord: Equatable {
    let id: String
    let version: String
    let processingState: String
    let uploadedDate: Date?
}

struct BetaGroupRecord: Equatable {
    let id: String
    let name: String
    let isInternal: Bool
}

struct BetaDetailRecord {
    let id: String
    let autoNotifyEnabled: Bool
    let externalBuildState: String
}

func base64URLEncode(_ data: Data) -> String {
    data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

func parseISO8601(_ raw: String?) -> Date? {
    guard let raw else { return nil }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractional.date(from: raw) {
        return date
    }
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    return plain.date(from: raw)
}

func selectUploadedBuild(
    builds: [BuildRecord],
    preExistingIDs: Set<String>,
    uploadStarted: Date?
) -> BuildRecord? {
    if !preExistingIDs.isEmpty {
        if let fresh = builds.first(where: { !preExistingIDs.contains($0.id) }) {
            return fresh
        }
    }
    if let uploadStarted {
        let cutoff = uploadStarted.addingTimeInterval(-90)
        return builds.first { build in
            guard let uploaded = build.uploadedDate else { return false }
            return uploaded >= cutoff && !preExistingIDs.contains(build.id)
        }
    }
    return preExistingIDs.isEmpty ? builds.first : nil
}

func filterExternalGroups(
    groups: [BetaGroupRecord],
    requestedNames: [String]
) -> [BetaGroupRecord] {
    let external = groups.filter { !$0.isInternal }
    let wanted = Set(requestedNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
    if wanted.isEmpty {
        return external
    }
    return external.filter { wanted.contains($0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) }
}

final class ASCClient {
    private let keyID: String
    private let issuerID: String
    private let privateKey: P256.Signing.PrivateKey
    private var cachedToken: String?
    private var tokenExpiresAt: Date = .distantPast
    private let baseURL = URL(string: "https://api.appstoreconnect.apple.com")!

    init(keyID: String, issuerID: String, pem: String) throws {
        self.keyID = keyID
        self.issuerID = issuerID
        self.privateKey = try P256.Signing.PrivateKey(pemRepresentation: pem)
    }

    func token(now: Date = Date()) throws -> String {
        if let cachedToken, now.addingTimeInterval(180) < tokenExpiresAt {
            return cachedToken
        }
        let iat = Int(now.timeIntervalSince1970)
        let exp = iat + 900
        let header: [String: Any] = ["alg": "ES256", "kid": keyID, "typ": "JWT"]
        let payload: [String: Any] = ["iss": issuerID, "iat": iat, "exp": exp, "aud": "appstoreconnect-v1"]
        let headerPart = base64URLEncode(try JSONSerialization.data(withJSONObject: header))
        let payloadPart = base64URLEncode(try JSONSerialization.data(withJSONObject: payload))
        let signingInput = "\(headerPart).\(payloadPart)"
        let signature = try privateKey.signature(for: Data(signingInput.utf8)).rawRepresentation
        let jwt = "\(signingInput).\(base64URLEncode(signature))"
        cachedToken = jwt
        tokenExpiresAt = Date(timeIntervalSince1970: TimeInterval(exp))
        return jwt
    }

    func request(
        method: String,
        path: String,
        body: Any? = nil
    ) async throws -> (status: Int, json: [String: Any], raw: String) {
        guard let url = URL(string: path, relativeTo: baseURL) else {
            throw ASCError(status: 0, body: "Invalid URL path: \(path)")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(try token())", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let raw = String(decoding: data, as: UTF8.self)
        let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return (status, parsed, raw)
    }

    func appID(bundleID: String) async throws -> String {
        let encoded = bundleID.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? bundleID
        let res = try await request(method: "GET", path: "/v1/apps?filter[bundleId]=\(encoded)&limit=1")
        guard (200..<300).contains(res.status) else {
            throw ASCError(status: res.status, body: res.raw)
        }
        guard let data = res.json["data"] as? [[String: Any]],
              let first = data.first,
              let id = first["id"] as? String
        else {
            throw ASCError(status: res.status, body: "App not found for bundle ID \(bundleID)")
        }
        return id
    }

    func recentBuilds(appID: String, limit: Int = 20) async throws -> [BuildRecord] {
        let path = "/v1/builds?filter[app]=\(appID)&sort=-uploadedDate&limit=\(limit)&fields[builds]=version,processingState,uploadedDate"
        let res = try await request(method: "GET", path: path)
        guard (200..<300).contains(res.status) else {
            throw ASCError(status: res.status, body: res.raw)
        }
        let items = res.json["data"] as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            let attrs = item["attributes"] as? [String: Any] ?? [:]
            return BuildRecord(
                id: id,
                version: attrs["version"] as? String ?? "",
                processingState: attrs["processingState"] as? String ?? "",
                uploadedDate: parseISO8601(attrs["uploadedDate"] as? String)
            )
        }
    }

    func betaDetail(buildID: String) async throws -> BetaDetailRecord {
        let res = try await request(method: "GET", path: "/v1/builds/\(buildID)/buildBetaDetail")
        guard (200..<300).contains(res.status) else {
            throw ASCError(status: res.status, body: res.raw)
        }
        guard let data = res.json["data"] as? [String: Any],
              let id = data["id"] as? String
        else {
            throw ASCError(status: res.status, body: "Missing buildBetaDetail for build \(buildID)")
        }
        let attrs = data["attributes"] as? [String: Any] ?? [:]
        return BetaDetailRecord(
            id: id,
            autoNotifyEnabled: attrs["autoNotifyEnabled"] as? Bool ?? false,
            externalBuildState: attrs["externalBuildState"] as? String ?? ""
        )
    }

    func setNonExemptEncryptionFalse(buildID: String) async throws {
        let body: [String: Any] = [
            "data": [
                "type": "builds",
                "id": buildID,
                "attributes": ["usesNonExemptEncryption": false],
            ]
        ]
        let res = try await request(method: "PATCH", path: "/v1/builds/\(buildID)", body: body)
        guard (200..<300).contains(res.status) else {
            throw ASCError(status: res.status, body: res.raw)
        }
    }

    func enableAutoNotify(detailID: String) async throws {
        let body: [String: Any] = [
            "data": [
                "type": "buildBetaDetails",
                "id": detailID,
                "attributes": ["autoNotifyEnabled": true],
            ]
        ]
        let res = try await request(method: "PATCH", path: "/v1/buildBetaDetails/\(detailID)", body: body)
        guard (200..<300).contains(res.status) else {
            throw ASCError(status: res.status, body: res.raw)
        }
    }

    func setWhatsNew(buildID: String, locale: String = "en-US", text: String) async throws {
        let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
        let note = trimmed.isEmpty ? "Bug fixes and improvements." : trimmed
        let existing = try await request(method: "GET", path: "/v1/builds/\(buildID)/betaBuildLocalizations")
        guard (200..<300).contains(existing.status) else {
            throw ASCError(status: existing.status, body: existing.raw)
        }
        let items = existing.json["data"] as? [[String: Any]] ?? []
        if let match = items.first(where: { (($0["attributes"] as? [String: Any])?["locale"] as? String) == locale }),
           let locID = match["id"] as? String {
            let body: [String: Any] = [
                "data": [
                    "type": "betaBuildLocalizations",
                    "id": locID,
                    "attributes": ["whatsNew": note],
                ]
            ]
            let res = try await request(method: "PATCH", path: "/v1/betaBuildLocalizations/\(locID)", body: body)
            guard (200..<300).contains(res.status) else {
                throw ASCError(status: res.status, body: res.raw)
            }
            return
        }
        let body: [String: Any] = [
            "data": [
                "type": "betaBuildLocalizations",
                "attributes": ["locale": locale, "whatsNew": note],
                "relationships": [
                    "build": ["data": ["type": "builds", "id": buildID]]
                ],
            ]
        ]
        let res = try await request(method: "POST", path: "/v1/betaBuildLocalizations", body: body)
        guard (200..<300).contains(res.status) else {
            throw ASCError(status: res.status, body: res.raw)
        }
    }

    func betaGroups(appID: String) async throws -> [BetaGroupRecord] {
        let res = try await request(method: "GET", path: "/v1/apps/\(appID)/betaGroups?limit=200")
        guard (200..<300).contains(res.status) else {
            throw ASCError(status: res.status, body: res.raw)
        }
        let items = res.json["data"] as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            let attrs = item["attributes"] as? [String: Any] ?? [:]
            return BetaGroupRecord(
                id: id,
                name: attrs["name"] as? String ?? "",
                isInternal: attrs["isInternalGroup"] as? Bool ?? false
            )
        }
    }

    func attachToGroups(buildID: String, groupIDs: [String]) async throws {
        let body: [String: Any] = [
            "data": groupIDs.map { ["type": "betaGroups", "id": $0] }
        ]
        let res = try await request(method: "POST", path: "/v1/builds/\(buildID)/relationships/betaGroups", body: body)
        guard (200..<300).contains(res.status) || res.status == 204 else {
            throw ASCError(status: res.status, body: res.raw)
        }
    }

    func submitForBetaReview(buildID: String) async throws -> String {
        let body: [String: Any] = [
            "data": [
                "type": "betaAppReviewSubmissions",
                "relationships": [
                    "build": ["data": ["type": "builds", "id": buildID]]
                ],
            ]
        ]
        let res = try await request(method: "POST", path: "/v1/betaAppReviewSubmissions", body: body)
        if (200..<300).contains(res.status) {
            let state = ((res.json["data"] as? [String: Any])?["attributes"] as? [String: Any])?["betaReviewState"] as? String
            return state ?? "SUBMITTED"
        }
        if res.status == 409 {
            return "ALREADY_SUBMITTED"
        }
        throw ASCError(status: res.status, body: res.raw)
    }
}

func runSelfTest() throws {
    let key = P256.Signing.PrivateKey()
    let client = try ASCClient(keyID: "TESTKEY123", issuerID: "00000000-0000-0000-0000-000000000000", pem: key.pemRepresentation)
    let jwt = try client.token()
    let parts = jwt.split(separator: ".")
    guard parts.count == 3 else {
        throw ASCError(status: 0, body: "Invalid JWT part count: \(parts.count)")
    }
    var sigB64 = String(parts[2])
        .replacingOccurrences(of: "-", with: "+")
        .replacingOccurrences(of: "_", with: "/")
    while sigB64.count % 4 != 0 { sigB64.append("=") }
    guard let sigData = Data(base64Encoded: sigB64) else {
        throw ASCError(status: 0, body: "Could not decode JWT signature")
    }
    let signature = try P256.Signing.ECDSASignature(rawRepresentation: sigData)
    let signingInput = Data("\(parts[0]).\(parts[1])".utf8)
    guard key.publicKey.isValidSignature(signature, for: signingInput) else {
        throw ASCError(status: 0, body: "JWT ES256 signature verification failed")
    }

    let now = Date()
    let builds = [
        BuildRecord(id: "b2", version: "25", processingState: "VALID", uploadedDate: now),
        BuildRecord(id: "b1", version: "24", processingState: "VALID", uploadedDate: now.addingTimeInterval(-600)),
    ]
    guard selectUploadedBuild(builds: builds, preExistingIDs: ["b1"], uploadStarted: now.addingTimeInterval(-30))?.id == "b2" else {
        throw ASCError(status: 0, body: "Build selection by preExistingIDs failed")
    }
    guard selectUploadedBuild(builds: [builds[1]], preExistingIDs: ["b1"], uploadStarted: now.addingTimeInterval(-30)) == nil else {
        throw ASCError(status: 0, body: "Build selection should ignore pre-existing build")
    }

    let groups = [
        BetaGroupRecord(id: "g1", name: "App Store Connect Users", isInternal: true),
        BetaGroupRecord(id: "g2", name: "External Testers", isInternal: false),
        BetaGroupRecord(id: "g3", name: "Beta Friends", isInternal: false),
    ]
    guard filterExternalGroups(groups: groups, requestedNames: []).map(\.id) == ["g2", "g3"] else {
        throw ASCError(status: 0, body: "External group default filtering failed")
    }
    guard filterExternalGroups(groups: groups, requestedNames: [" external testers "]).map(\.id) == ["g2"] else {
        throw ASCError(status: 0, body: "External group name filtering failed")
    }
    print("PASS testflight_distribute self-test")
}

func parseArg(_ flag: String, in args: [String]) -> String? {
    guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
    return args[idx + 1]
}

func makeClientFromEnv() throws -> ASCClient {
    let env = ProcessInfo.processInfo.environment
    guard let keyPath = env["ASC_KEY_PATH"], !keyPath.isEmpty else {
        throw ASCError(status: 0, body: "Missing ASC_KEY_PATH")
    }
    guard let keyID = env["ASC_KEY_ID"], !keyID.isEmpty else {
        throw ASCError(status: 0, body: "Missing ASC_KEY_ID")
    }
    guard let issuerID = env["ASC_ISSUER_ID"], !issuerID.isEmpty else {
        throw ASCError(status: 0, body: "Missing ASC_ISSUER_ID")
    }
    let pem = try String(contentsOfFile: keyPath, encoding: .utf8)
    return try ASCClient(keyID: keyID, issuerID: issuerID, pem: pem)
}

func defaultWhatsNew() -> String {
    let env = ProcessInfo.processInfo.environment
    if let custom = env["TESTFLIGHT_WHATS_NEW"], !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return custom
    }
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    proc.arguments = ["log", "-1", "--pretty=%s"]
    let pipe = Pipe()
    proc.standardOutput = pipe
    proc.standardError = FileHandle.nullDevice
    if (try? proc.run()) != nil {
        proc.waitUntilExit()
        if proc.terminationStatus == 0 {
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                return text
            }
        }
    }
    return "Bug fixes and improvements."
}

let args = Array(CommandLine.arguments.dropFirst())
let bundleID = parseArg("--bundle-id", in: args) ?? "app.syncedvector.river"

Task {
    do {
        if args.contains("--self-test") {
            try runSelfTest()
            exit(0)
        }
        let client = try makeClientFromEnv()
        let appID = try await client.appID(bundleID: bundleID)

        if args.contains("--snapshot") {
            let builds = try await client.recentBuilds(appID: appID, limit: 25)
            for build in builds {
                print(build.id)
            }
            exit(0)
        }

        guard args.contains("--distribute") else {
            fputs("Usage: testflight_distribute.swift --snapshot|--distribute|--self-test [--bundle-id ID] [--pre-builds FILE] [--upload-started EPOCH]\n", stderr)
            exit(2)
        }

        var preExistingIDs = Set<String>()
        if let prePath = parseArg("--pre-builds", in: args),
           let content = try? String(contentsOfFile: prePath, encoding: .utf8) {
            for line in content.split(whereSeparator: \.isNewline) {
                let id = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if !id.isEmpty {
                    preExistingIDs.insert(id)
                }
            }
        }
        let uploadStarted = parseArg("--upload-started", in: args)
            .flatMap(TimeInterval.init)
            .map { Date(timeIntervalSince1970: $0) }

        let env = ProcessInfo.processInfo.environment
        let timeoutSeconds = env["TESTFLIGHT_POLL_TIMEOUT"].flatMap(TimeInterval.init) ?? 1800
        let deadline = Date().addingTimeInterval(timeoutSeconds)

        var readyBuild: BuildRecord?
        var lastLoggedState = ""
        while Date() < deadline {
            do {
                let builds = try await client.recentBuilds(appID: appID, limit: 15)
                if let candidate = selectUploadedBuild(
                    builds: builds,
                    preExistingIDs: preExistingIDs,
                    uploadStarted: uploadStarted
                ) {
                    let stateLine = "build \(candidate.version) (\(candidate.id)): \(candidate.processingState)"
                    if stateLine != lastLoggedState {
                        print("TestFlight processing \(stateLine)")
                        fflush(stdout)
                        lastLoggedState = stateLine
                    }
                    if candidate.processingState == "VALID" {
                        readyBuild = candidate
                        break
                    }
                    if candidate.processingState == "FAILED" || candidate.processingState == "INVALID" {
                        throw ASCError(status: 0, body: "Uploaded build \(candidate.version) failed App Store Connect processing (\(candidate.processingState))")
                    }
                } else if lastLoggedState != "waiting" {
                    print("Waiting for newly uploaded TestFlight build to appear in App Store Connect...")
                    fflush(stdout)
                    lastLoggedState = "waiting"
                }
            } catch let err as ASCError where err.status >= 500 || err.status == 429 {
                fputs("Transient App Store Connect error, retrying: \(err)\n", stderr)
            } catch let err as URLError {
                fputs("Transient network error, retrying: \(err.localizedDescription)\n", stderr)
            }
            try await Task.sleep(for: .seconds(15))
        }

        guard let build = readyBuild else {
            throw ASCError(status: 0, body: "Timed out waiting for uploaded TestFlight build to finish processing")
        }

        var detail = try await client.betaDetail(buildID: build.id)
        for _ in 0..<12 where detail.externalBuildState == "PROCESSING" {
            try await Task.sleep(for: .seconds(5))
            detail = try await client.betaDetail(buildID: build.id)
        }
        if detail.externalBuildState == "MISSING_EXPORT_COMPLIANCE" {
            try await client.setNonExemptEncryptionFalse(buildID: build.id)
        }
        if !detail.autoNotifyEnabled {
            try await client.enableAutoNotify(detailID: detail.id)
        }

        let whatsNew = defaultWhatsNew()
        try await client.setWhatsNew(buildID: build.id, text: whatsNew)

        let allGroups = try await client.betaGroups(appID: appID)
        let requested = (env["TESTFLIGHT_EXTERNAL_GROUP"] ?? "")
            .split(separator: ",")
            .map(String.init)
        let targets = filterExternalGroups(groups: allGroups, requestedNames: requested)
        guard !targets.isEmpty else {
            let available = allGroups.filter { !$0.isInternal }.map(\.name).joined(separator: ", ")
            throw ASCError(status: 0, body: "No matching external TestFlight beta groups found (available external groups: [\(available)])")
        }

        try await client.attachToGroups(buildID: build.id, groupIDs: targets.map(\.id))
        let groupNames = targets.map(\.name).joined(separator: ", ")

        let updatedDetail = try await client.betaDetail(buildID: build.id)
        let reviewState: String
        if ["IN_BETA_TESTING", "BETA_APPROVED", "IN_BETA_REVIEW"].contains(updatedDetail.externalBuildState) {
            reviewState = updatedDetail.externalBuildState
        } else {
            reviewState = try await client.submitForBetaReview(buildID: build.id)
        }

        print("Submitted TestFlight build \(build.version) (\(build.id)) to external group(s): \(groupNames) [state: \(reviewState)]")
        exit(0)
    } catch {
        fputs("ERROR: \(error)\n", stderr)
        exit(1)
    }
}

dispatchMain()
