import Foundation
import Darwin

package enum NativeAssetRole: String, Codable, Sendable {
    case ruleSet, publicCertificate, publicDirectory, logDestination, genericFile, privateKey, authenticationCredential, oauthCredential, cache
}
package enum NativeAssetSensitivity: String, Codable, Sendable { case callerVerifiedNonSecret, protectedMaterial, unknown }
package enum NativeAssetMutability: String, Codable, Sendable { case localSnapshot, remoteMutable, derivedCache, unknown }
package enum NativeAssetState: String, Codable, Sendable {
    case snapshotReady, previewReady, workDirectoryRequired, authorizationRequired, crossBasisRequiresConsent
    case protectedReference, unknownSensitivity, remoteMutable, cacheMutable, unknownMutability
    case missing, unsafeLinkOrType, changedSincePreview, staleReference, resourceUnavailable, cancelled, unavailable
}
package struct NativeWorkDirectoryRecord: Codable, Equatable, Sendable {
    package let path: String
    package let identity: NativeFileIdentity
    package let selection: String
}
package struct NativeWorkDirectorySelection: Sendable {
    package let record: NativeWorkDirectoryRecord
    package init(explicitURL: URL) throws {
        guard explicitURL.isFileURL else { throw NativeImportFailure.invalidAuthorization }
        try assetValidateTraversal(explicitURL.path, includeFinalDirectory: true)
        let path = try assetNormalizedPath(explicitURL.path)
        let directory = try StoreDirectory.absolute(path)
        record = .init(path: path, identity: directory.identity, selection: "callerExplicit")
    }
    func verifyAttached() throws {
        let current = try StoreDirectory.absolute(record.path)
        guard current.identity.sameObject(record.identity) else { throw NativeImportFailure.staleVector }
    }
}
package struct NativeAssetReferenceRecord: Codable, Equatable, Sendable {
    package let id: UUID
    package let documentID: UUID
    package let draftGeneration: UInt64
    package let nodeID: UInt64
    package let sourceDigest: String
    package let valueDigest: String
    package let pointer: String
    package let originalLexeme: Data
    package let role: NativeAssetRole
    package let sensitivity: NativeAssetSensitivity
    package let mutability: NativeAssetMutability
    package let selectedBase: NativeWorkDirectoryRecord?
    package let resolvedPath: String?
    package let state: NativeAssetState
    package let fileIdentity: NativeFileIdentity?
    package let snapshotDigest: String?
    package var directory: NativePublicDirectoryRecord? = nil
    package var crossBasisConsent: Bool? = nil
}
package struct NativeAssetReference: Sendable {
    package let id: UUID
    package let revision: NativeRevisionToken
    package let ref: NativeNodeReference
    package let pointer: String
    package let originalLexeme: Data
    package let scalarPath: String
    package let role: NativeAssetRole
    package let sensitivity: NativeAssetSensitivity
    package let mutability: NativeAssetMutability
    let mandatoryProtected: Bool
    package init(snapshot: NativeDocumentSnapshot, pointer: String, role: NativeAssetRole,
        sensitivity: NativeAssetSensitivity, mutability: NativeAssetMutability = .localSnapshot, id: UUID = UUID()) throws {
        guard case let .unique(ref) = snapshot.resolve(pointer), case let .string(value) = try snapshot.value(ref),
              let scalar = value.scalarValue else { throw NativeImportFailure.invalidSource("asset reference is not a unique scalar string") }
        self.id = id; revision = snapshot.revision; self.ref = ref; self.pointer = pointer
        originalLexeme = value.rawToken; scalarPath = scalar; self.role = role; self.sensitivity = sensitivity; self.mutability = mutability
        mandatoryProtected = try Self.knownProtected(snapshot, ref: ref)
    }
    private static func knownProtected(_ snapshot: NativeDocumentSnapshot, ref: NativeNodeReference) throws -> Bool {
        guard let doc = snapshot.document else { return true }
        let index = try doc.checkedIndex(ref, documentID: snapshot.revision.documentID, generation: snapshot.revision.draftGeneration)
        guard let member = doc.nodes[index].memberIndex else { return false }
        let key = doc.members[member].key
        // These are protected core material fields, not grants derived from ordinary annotations.
        if ["private_key", "private_key_path"].contains(where: { key == NativeKeyIdentity($0) }) { return true }
        guard ["credential_path", "config_path", "cache_path"].contains(where: { key == NativeKeyIdentity($0) }),
              let owner = doc.nodes[index].parentIndex,
              let array = doc.nodes[owner].parentIndex, let arrayMember = doc.nodes[array].memberIndex,
              doc.nodes[array].parentIndex == doc.rootIndex,
              doc.members[arrayMember].key == NativeKeyIdentity("services") else { return false }
        let types = doc.nodes[owner].memberIndices.filter { doc.members[$0].key == NativeKeyIdentity("type") }
        guard types.count == 1 else { return true }
        let value = doc.nodes[doc.members[types[0]].valueNodeIndex]
        guard value.kind == .string, let type = try doc.decodedString(at: value.tokenIndex).scalarProjection else { return true }
        // Fixed upstream owner/leaf contracts. Other config/cache paths are not classified by name alone.
        return (key == NativeKeyIdentity("credential_path") && (type == "ccm" || type == "ocm")) ||
            (key == NativeKeyIdentity("config_path") && type == "derp") ||
            (key == NativeKeyIdentity("cache_path") && type == "ssm-api")
    }
}
package struct NativeAssetReadCapability: Sendable {
    package let referenceID: UUID
    package let sourceDigest: String
    package let exactResolvedPath: String
    package let allowsCrossBasis: Bool
    package let nonSecretAttestation: String
    package init(reference: NativeAssetReference, explicitlyAllowedURL: URL, allowsCrossBasis: Bool = false,
        nonSecretAttestation: String) throws {
        guard explicitlyAllowedURL.isFileURL, !nonSecretAttestation.isEmpty else { throw NativeImportFailure.invalidAuthorization }
        referenceID = reference.id; sourceDigest = reference.revision.draftSourceDigest.hex
        exactResolvedPath = try assetNormalizedPath(explicitlyAllowedURL.path)
        self.allowsCrossBasis = allowsCrossBasis; self.nonSecretAttestation = nonSecretAttestation
    }
}
package struct NativeAssetPreview: Sendable {
    package let record: NativeAssetReferenceRecord
    package let readAttempts: Int
}
package struct NativeAssetSnapshotResult: Sendable {
    package let record: NativeAssetReferenceRecord
    package let readAttempts: Int
    package let snapshot: NativeSourceSnapshot?
    package var suppliedAsset: NativeProvidedAsset? { snapshot.map { .init(id: record.id, bytes: $0.source.bytes) } }
}
package struct NativeAssetReadHooks: Sendable {
    // Controlled file-layer verification hooks; never a core constructor or runtime callback.
    let beforeReadOpen: @Sendable () throws -> Void
    let payloadRead: @Sendable (Int) -> Void
    package init(beforeReadOpen: @escaping @Sendable () throws -> Void = {}, payloadRead: @escaping @Sendable (Int) -> Void = { _ in }) {
        self.beforeReadOpen = beforeReadOpen; self.payloadRead = payloadRead
    }
}
package enum NativeAssetResolver {
    package static func preview(reference: NativeAssetReference, current: NativeDocumentSnapshot,
        workDirectory: NativeWorkDirectorySelection?, capability: NativeAssetReadCapability? = nil,
        cancellation: NativeCancellation? = nil) throws -> NativeAssetPreview {
        let basis = try resolve(reference, current: current, workDirectory: workDirectory, capability: capability)
        if basis.state != .previewReady { return .init(record: basis, readAttempts: 0) }
        do {
            try storeCheckpoint(cancellation)
            try checkBase(workDirectory)
            try checkTraversal(reference, workDirectory)
            if reference.role == .publicDirectory {
                let inventory = try NativePublicDirectory.capture(basis.resolvedPath!)
                var value = record(reference, base: workDirectory?.record, path: basis.resolvedPath, state: .previewReady, identity: inventory.identity)
                value.directory = inventory; value.crossBasisConsent = capability?.allowsCrossBasis
                return .init(record: value, readAttempts: 1)
            }
            let file = try openIdentity(basis.resolvedPath!)
            var value = record(reference, base: workDirectory?.record, path: basis.resolvedPath, state: .previewReady, identity: file)
            value.crossBasisConsent = capability?.allowsCrossBasis
            return .init(record: value, readAttempts: 1)
        } catch { return .init(record: record(reference, base: workDirectory?.record, path: basis.resolvedPath,
            state: state(error)), readAttempts: 1) }
    }
    package static func snapshot(reference: NativeAssetReference, current: NativeDocumentSnapshot,
        workDirectory: NativeWorkDirectorySelection?, capability: NativeAssetReadCapability?, expected: NativeAssetPreview,
        maximumBytes: Int? = nil, cancellation: NativeCancellation? = nil, hooks: NativeAssetReadHooks = .init()) throws -> NativeAssetSnapshotResult {
        let basis = try resolve(reference, current: current, workDirectory: workDirectory, capability: capability)
        if basis.state != .previewReady { return .init(record: basis, readAttempts: 0, snapshot: nil) }
        guard expected.record.id == reference.id, expected.record.state == .previewReady,
              expected.record.sourceDigest == reference.revision.draftSourceDigest.hex,
              expected.record.selectedBase == workDirectory?.record,
              expected.record.resolvedPath.map({ Data($0.utf8) }) == basis.resolvedPath.map({ Data($0.utf8) }),
              let identity = expected.record.fileIdentity else { throw NativeImportFailure.invalidAuthorization }
        do {
            try storeCheckpoint(cancellation); try checkBase(workDirectory); try checkTraversal(reference, workDirectory)
            if reference.role == .publicDirectory {
                guard let inventory = expected.record.directory else { throw NativeImportFailure.invalidAuthorization }
                let bytes = try NativePublicDirectory.read(basis.resolvedPath!, expected: inventory, maximumBytes: maximumBytes ?? 16 * 1024 * 1024, hooks: hooks)
                let digest = NativeDigest.hash(bytes).hex
                let snapshot = try NativeSourceSnapshot(bytes: bytes, originPath: basis.resolvedPath!, role: reference.role.rawValue, callerVerifiedNonSecretDigest: digest, id: reference.id)
                var value = record(reference, base: workDirectory?.record, path: basis.resolvedPath, state: .snapshotReady, identity: inventory.identity, digest: digest)
                value.directory = inventory; value.crossBasisConsent = capability?.allowsCrossBasis
                return .init(record: value, readAttempts: 1, snapshot: snapshot)
            }
            guard try openIdentity(basis.resolvedPath!) == identity else {
                return .init(record: record(reference, base: workDirectory?.record, path: basis.resolvedPath, state: .changedSincePreview), readAttempts: 1, snapshot: nil)
            }
            try hooks.beforeReadOpen()
            let file = try readExpected(basis.resolvedPath!, expected: identity, maximumBytes: maximumBytes, cancellation: cancellation, hooks: hooks)
            let snapshot = try NativeSourceSnapshot(bytes: file.data, originPath: basis.resolvedPath!, role: reference.role.rawValue,
                callerVerifiedNonSecretDigest: file.guardValue.digest, id: reference.id)
            var value = record(reference, base: workDirectory?.record, path: basis.resolvedPath, state: .snapshotReady, identity: identity, digest: file.guardValue.digest)
            value.crossBasisConsent = capability?.allowsCrossBasis
            return .init(record: value, readAttempts: 1, snapshot: snapshot)
        } catch { return .init(record: record(reference, base: workDirectory?.record, path: basis.resolvedPath,
            state: state(error)), readAttempts: 1, snapshot: nil) }
    }
    private static func resolve(_ ref: NativeAssetReference, current: NativeDocumentSnapshot,
        workDirectory: NativeWorkDirectorySelection?, capability: NativeAssetReadCapability?) throws -> NativeAssetReferenceRecord {
        func result(_ state: NativeAssetState, _ path: String? = nil) -> NativeAssetReferenceRecord { record(ref, base: workDirectory?.record, path: path, state: state) }
        if ref.mandatoryProtected || ref.role == .privateKey || ref.role == .authenticationCredential || ref.role == .oauthCredential || ref.sensitivity == .protectedMaterial {
            return result(.protectedReference)
        }
        if ref.sensitivity != .callerVerifiedNonSecret { return result(.unknownSensitivity) }
        guard current.revision == ref.revision, case let .string(value) = try current.value(ref.ref), value.rawToken == ref.originalLexeme else { return result(.staleReference) }
        if ref.mutability == .remoteMutable || ["http", "https"].contains(URLComponents(string: ref.scalarPath)?.scheme?.lowercased() ?? "") { return result(.remoteMutable) }
        if ref.mutability == .derivedCache || ref.role == .cache { return result(.cacheMutable) }
        if ref.mutability == .unknown { return result(.unknownMutability) }
        let absolute = ref.scalarPath.hasPrefix("/")
        if !absolute && workDirectory == nil { return result(.workDirectoryRequired) }
        let path = try assetNormalizedPath(absolute ? ref.scalarPath : workDirectory!.record.path + "/" + ref.scalarPath)
        guard let capability else { return result(.authorizationRequired, path) }
        guard capability.referenceID == ref.id, capability.sourceDigest == ref.revision.draftSourceDigest.hex,
              Data(capability.exactResolvedPath.utf8) == Data(path.utf8), !capability.nonSecretAttestation.isEmpty else {
            return result(.authorizationRequired, path)
        }
        if !absolute, let base = workDirectory?.record.path,
           !Data(path.utf8).starts(with: Data((base == "/" ? "/" : base + "/").utf8)),
           !capability.allowsCrossBasis { return result(.crossBasisRequiresConsent, path) }
        return result(.previewReady, path)
    }
    private static func checkBase(_ selection: NativeWorkDirectorySelection?) throws {
        guard let selection else { return }
        let current = try StoreDirectory.absolute(selection.record.path)
        guard current.identity.sameObject(selection.record.identity) else { throw NativeStoreFailure.changedFile("workDirectory") }
    }
    private static func checkTraversal(_ reference: NativeAssetReference, _ work: NativeWorkDirectorySelection?) throws {
        let absolute = reference.scalarPath.hasPrefix("/")
        let raw = absolute ? reference.scalarPath : work!.record.path + "/" + reference.scalarPath
        // Core BasePath keeps absolute names verbatim: a final slash still requires a directory.
        // Relative Join cleans the final slash. Preserve both native lexemes and this distinction.
        try assetValidateTraversal(raw, includeFinalDirectory: reference.role == .publicDirectory || (absolute && reference.scalarPath.hasSuffix("/")))
    }
    // Verification consumes an existing explicit snapshot; it never creates a new consent or digest.
    package static func verifyConfirmed(_ reference: NativeAssetReferenceRecord, nativePath: String, workDirectory: NativeWorkDirectoryRecord) throws {
        guard NativeProductAssetSecurity.protectedRole(reference.pointer) == nil,
              ![NativeAssetRole.privateKey, .authenticationCredential, .oauthCredential, .cache, .logDestination].contains(reference.role),
              reference.state == .snapshotReady, reference.sensitivity == .callerVerifiedNonSecret,
              reference.mutability == .localSnapshot, let identity = reference.fileIdentity, let expectedDigest = reference.snapshotDigest else {
            throw NativeImportFailure.invalidAuthorization
        }
        let absolute = nativePath.hasPrefix("/")
        if !absolute {
            guard let selected = reference.selectedBase, selected.path == workDirectory.path,
                  selected.identity.device == workDirectory.identity.device, selected.identity.inode == workDirectory.identity.inode else { throw NativeImportFailure.staleVector }
        }
        let raw = absolute ? nativePath : workDirectory.path + "/" + nativePath
        try assetValidateTraversal(raw, includeFinalDirectory: reference.directory != nil || (absolute && nativePath.hasSuffix("/")))
        let path = try assetNormalizedPath(raw)
        guard path == reference.resolvedPath else { throw NativeImportFailure.invalidAuthorization }
        if !absolute, !path.hasPrefix(workDirectory.path == "/" ? "/" : workDirectory.path + "/"), reference.crossBasisConsent == false { throw NativeImportFailure.invalidAuthorization }
        // Legacy DATA snapshotReady records were produced only after the same resolver's cross-basis gate.
        let digest: String
        if let inventory = reference.directory {
            digest = NativeDigest.hash(try NativePublicDirectory.read(path, expected: inventory, maximumBytes: 16 * 1024 * 1024)).hex
        } else {
            digest = try readExpected(path, expected: identity, maximumBytes: nil, cancellation: nil, hooks: .init()).guardValue.digest
        }
        guard digest == expectedDigest else { throw NativeStoreFailure.changedFile("confirmed asset bytes") }
    }
    static func readExpected(_ path: String, expected: NativeFileIdentity, maximumBytes: Int?,
        cancellation: NativeCancellation?, hooks: NativeAssetReadHooks) throws -> StoreFile {
        let (directory, name) = try parent(path); try directory.checkAttached(); try storeCheckpoint(cancellation)
        let fd = openat(directory.fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw NativeStoreFailure.io("asset read open", errno) }; defer { close(fd) }
        var before = stat(), named = stat()
        guard fstat(fd, &before) == 0, fstatat(directory.fd, name, &named, AT_SYMLINK_NOFOLLOW) == 0 else { throw NativeStoreFailure.io("asset read stat", errno) }
        guard before.st_mode & S_IFMT == S_IFREG, before.st_nlink == 1, named.st_mode & S_IFMT == S_IFREG,
              NativeFileIdentity(before) == expected, NativeFileIdentity(named) == expected else { throw NativeStoreFailure.changedFile("asset before payload read") }
        guard before.st_size >= 0, before.st_size <= Int64(Int.max) else { throw NativeStoreFailure.unsafePath("asset size") }
        if let maximumBytes, before.st_size > maximumBytes { throw NativeStoreFailure.resourceUnavailable(required: Int(before.st_size), budget: maximumBytes) }
        var bytes = Data(), buffer = [UInt8](repeating: 0, count: 65536); bytes.reserveCapacity(Int(before.st_size))
        while true {
            try storeCheckpoint(cancellation)
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0 { if errno == EINTR { continue }; throw NativeStoreFailure.io("asset read", errno) }
            if count == 0 { break }
            hooks.payloadRead(count)
            if let maximumBytes, count > maximumBytes - bytes.count { throw NativeStoreFailure.resourceUnavailable(required: bytes.count + count, budget: maximumBytes) }
            bytes.append(buffer, count: count)
        }
        var after = stat()
        guard fstat(fd, &after) == 0, fstatat(directory.fd, name, &named, AT_SYMLINK_NOFOLLOW) == 0,
              NativeFileIdentity(after) == expected, NativeFileIdentity(named) == expected,
              named.st_mode & S_IFMT == S_IFREG, after.st_nlink == 1, bytes.count == expected.size else { throw NativeStoreFailure.changedFile("asset after payload read") }
        try directory.checkAttached()
        return .init(data: bytes, guardValue: .init(identity: expected, digest: NativeDigest.hash(bytes).hex))
    }
    private static func parent(_ path: String) throws -> (StoreDirectory, String) {
        guard let split = path.lastIndex(of: "/"), path.index(after: split) < path.endIndex else { throw NativeStoreFailure.unsafePath(path) }
        return (try .absolute(split == path.startIndex ? "/" : String(path[..<split])), String(path[path.index(after: split)...]))
    }
    private static func openIdentity(_ path: String) throws -> NativeFileIdentity {
        let (directory, name) = try parent(path)
        let fd = openat(directory.fd, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw NativeStoreFailure.io("asset metadata open", errno) }; defer { close(fd) }
        var s = stat(), named = stat()
        guard fstat(fd, &s) == 0, fstatat(directory.fd, name, &named, AT_SYMLINK_NOFOLLOW) == 0 else { throw NativeStoreFailure.io("asset stat", errno) }
        guard s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1, named.st_mode & S_IFMT == S_IFREG,
              NativeFileIdentity(s) == NativeFileIdentity(named) else { throw NativeStoreFailure.unsafePath("asset link/type") }
        return .init(s)
    }
    private static func state(_ error: Error) -> NativeAssetState {
        switch error {
        case NativeStoreFailure.cancelled: return .cancelled
        case NativeStoreFailure.resourceUnavailable: return .resourceUnavailable
        case NativeStoreFailure.unsafePath: return .unsafeLinkOrType
        case NativeStoreFailure.changedFile: return .changedSincePreview
        case let NativeStoreFailure.io(_, code):
            if code == ENOENT { return .missing }
            if code == ELOOP || code == ENOTDIR { return .unsafeLinkOrType }
            return .unavailable
        default: return .unavailable
        }
    }
    private static func record(_ ref: NativeAssetReference, base: NativeWorkDirectoryRecord?, path: String?, state: NativeAssetState,
        identity: NativeFileIdentity? = nil, digest: String? = nil) -> NativeAssetReferenceRecord {
        .init(id: ref.id, documentID: ref.revision.documentID, draftGeneration: ref.revision.draftGeneration,
            nodeID: ref.ref.entryOrElementID, sourceDigest: ref.revision.draftSourceDigest.hex, valueDigest: ref.ref.expectedValueDigest.hex,
            pointer: ref.pointer, originalLexeme: ref.originalLexeme, role: ref.role, sensitivity: ref.sensitivity,
            mutability: ref.mutability, selectedBase: base, resolvedPath: path, state: state, fileIdentity: identity, snapshotDigest: digest)
    }
}
// Validate the original traversal before using a lexical target proposal. Eliminated components
// must still be real no-follow directories; native path bytes are never rewritten by this gate.
func assetValidateTraversal(_ raw: String, includeFinalDirectory: Bool) throws {
    guard raw.hasPrefix("/"), !raw.contains("\0") else { throw NativeImportFailure.invalidAuthorization }
    let parts = raw.split(separator: "/"), traversed = includeFinalDirectory ? parts[...] : parts.dropLast()
    var fd = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { throw NativeStoreFailure.io("asset traversal root", errno) }; defer { close(fd) }
    for part in traversed {
        if part == "." { continue }
        let next = openat(fd, String(part), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard next >= 0 else { throw NativeStoreFailure.io("asset original traversal", errno) }
        close(fd); fd = next
    }
}
func assetNormalizedPath(_ value: String) throws -> String {
    guard value.hasPrefix("/"), !value.contains("\0") else { throw NativeImportFailure.invalidAuthorization }
    var parts: [Substring] = []
    for part in value.split(separator: "/") {
        if part == "." { continue }
        if part == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
        parts.append(part)
    }
    return "/" + parts.joined(separator: "/")
}

extension NativeAssetReferenceRecord {
    package func relocated(from oldWorkDirectory: String, to newSelection: NativeWorkDirectoryRecord) -> NativeAssetReferenceRecord {
        guard selectedBase?.path == oldWorkDirectory else { return self }
        let remappedResolvedPath: String?
        if let resolvedPath, resolvedPath.hasPrefix(oldWorkDirectory + "/") {
            remappedResolvedPath = newSelection.path + String(resolvedPath.dropFirst(oldWorkDirectory.count))
        } else if resolvedPath == oldWorkDirectory {
            remappedResolvedPath = newSelection.path
        } else {
            remappedResolvedPath = resolvedPath
        }
        return NativeAssetReferenceRecord(
            id: id,
            documentID: documentID,
            draftGeneration: draftGeneration,
            nodeID: nodeID,
            sourceDigest: sourceDigest,
            valueDigest: valueDigest,
            pointer: pointer,
            originalLexeme: originalLexeme,
            role: role,
            sensitivity: sensitivity,
            mutability: mutability,
            selectedBase: newSelection,
            resolvedPath: remappedResolvedPath,
            state: state,
            fileIdentity: fileIdentity,
            snapshotDigest: snapshotDigest,
            directory: directory,
            crossBasisConsent: crossBasisConsent
        )
    }
}

extension NativeMetadataDraft {
    /// Relocates a missing app-managed document `work` directory when its parent data root
    /// was renamed or moved (e.g., brand migration or isolated store clone) while leaving
    /// unrelated user-chosen external work directories untouched.
    @discardableResult
    package mutating func relocateMissingWorkspaceWorkDirectory(workspace: URL) -> NativeWorkDirectorySelection? {
        let oldWorkPath = workDirectory
        guard !oldWorkPath.isEmpty else { return nil }
        var existingStat = stat()
        if lstat(oldWorkPath, &existingStat) == 0 {
            return nil
        }
        guard errno == ENOENT else { return nil }

        let localWorkRaw = workspace.appendingPathComponent("work", isDirectory: true)
        let localWorkURL: URL
        if let real = realpath(localWorkRaw.path, nil) {
            defer { free(real) }
            localWorkURL = URL(fileURLWithPath: String(cString: real), isDirectory: true)
        } else {
            localWorkURL = localWorkRaw.standardizedFileURL
        }
        guard let localSelection = try? NativeWorkDirectorySelection(explicitURL: localWorkURL) else {
            return nil
        }

        let oldURL = URL(fileURLWithPath: oldWorkPath, isDirectory: true).standardizedFileURL
        let matchesWorkspaceSuffix = oldWorkPath.hasSuffix("/\(workspace.lastPathComponent)/work")
        let isManagedDocumentWorkDir = oldURL.lastPathComponent == "work"
            && UUID(uuidString: oldURL.deletingLastPathComponent().lastPathComponent) != nil
        let matchesInode = productData?.workDirectorySelection?.identity.sameObject(localSelection.record.identity) == true
            || documentContext?.workDirectorySelection?.identity.sameObject(localSelection.record.identity) == true
        guard matchesWorkspaceSuffix || isManagedDocumentWorkDir || matchesInode else {
            return nil
        }

        let newSelection = localSelection.record
        workDirectory = newSelection.path

        if var context = productData {
            if context.workDirectorySelection != nil {
                context.workDirectorySelection = newSelection
            }
            context.assetReferences = context.assetReferences.map {
                $0.relocated(from: oldWorkPath, to: newSelection)
            }
            if context.overlayResources != nil {
                context.overlayResources = nil
                context.overlayState?.confirmation = nil
            }
            if let outputs = context.coreOutputs,
               outputs.contains(where: { $0.workDirectory.path == oldWorkPath }) {
                context.coreOutputs = nil
            }
            productData = context
        }

        if let ctx = documentContext {
            let remappedSelection = ctx.workDirectorySelection?.path == oldWorkPath ? newSelection : ctx.workDirectorySelection
            let remappedAssets = ctx.assetReferences.map { $0.relocated(from: oldWorkPath, to: newSelection) }
            if remappedSelection != ctx.workDirectorySelection || remappedAssets != ctx.assetReferences {
                documentContext = NativeDocumentContext(
                    adapterVersion: ctx.adapterVersion,
                    sourceArchives: ctx.sourceArchives,
                    provenanceDigest: ctx.provenanceDigest,
                    provenanceFile: ctx.provenanceFile,
                    legacy: ctx.legacy,
                    workDirectorySelection: remappedSelection,
                    assetReferences: remappedAssets,
                    overlays: ctx.overlays,
                    candidateVectorDigest: ctx.candidateVectorDigest
                )
            }
        }

        return localSelection
    }
}
