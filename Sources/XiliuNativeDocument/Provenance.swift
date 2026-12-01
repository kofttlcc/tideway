import Foundation

package struct NativeSpanRecord: Codable, Equatable, Sendable {
    package let lower: Int
    package let upper: Int
    package init(_ span: NativeByteSpan) { lower = span.lower; upper = span.upper }
    init(_ lower: Int, _ upper: Int) { self.lower = lower; self.upper = upper }
    var span: NativeByteSpan { get throws { try .init(lower, upper) } }
}
package struct NativeSourceArchiveRecord: Codable, Equatable, Sendable {
    package let id: UUID
    package let originPath: String
    package let role: String
    package let digest: String
    package let byteCount: Int
    package let verification: String
    package let retainedFile: String?
}
package struct NativeSourceSnapshot: Sendable {
    package let record: NativeSourceArchiveRecord
    package let source: NativeByteSource
    /// The caller attests a scoped non-secret input. Matching a digest proves identity, not absence of secrets.
    package init(bytes: Data, originPath: String, role: String, callerVerifiedNonSecretDigest: String, id: UUID = UUID()) throws {
        let source = NativeByteSource(bytes)
        guard !originPath.isEmpty, !role.isEmpty, source.digest.hex == callerVerifiedNonSecretDigest else { throw NativeImportFailure.unverifiedSource }
        self.source = source
        record = .init(id: id, originPath: originPath, role: role, digest: source.digest.hex,
            byteCount: source.count, verification: "callerVerifiedNonSecret", retainedFile: nil)
    }
    /// Product GUI values can contain credentials. This is identity/provenance,
    /// never an attestation that the supplied configuration is non-secret.
    package init(productBytes: Data, originPath: String, role: String, id: UUID = UUID()) throws {
        guard !originPath.isEmpty, !role.isEmpty else { throw NativeImportFailure.unverifiedSource }
        let source = NativeByteSource(productBytes)
        self.source = source
        record = .init(id: id, originPath: originPath, role: role, digest: source.digest.hex,
            byteCount: source.count, verification: "productCredentialsPossible", retainedFile: nil)
    }
    func retained(at name: String) -> NativeSourceArchiveRecord {
        .init(id: record.id, originPath: record.originPath, role: record.role, digest: record.digest,
            byteCount: record.byteCount, verification: record.verification, retainedFile: name)
    }
}
package struct NativeOriginSpan: Codable, Equatable, Sendable {
    package let sourceID: UUID
    package let sourceDigest: String
    package let sourcePath: String
    package let inputPointer: String?
    package let span: NativeSpanRecord
    init(_ source: NativeSourceSnapshot, span: NativeByteSpan, pointer: String? = nil) {
        sourceID = source.record.id; sourceDigest = source.record.digest; sourcePath = source.record.originPath
        inputPointer = pointer; self.span = .init(span)
    }
    init(sourceID: UUID, sourceDigest: String, sourcePath: String, inputPointer: String?, span: NativeSpanRecord) {
        self.sourceID = sourceID; self.sourceDigest = sourceDigest; self.sourcePath = sourcePath
        self.inputPointer = inputPointer; self.span = span
    }
}
package enum NativeProvenanceKind: String, Codable, Sendable { case source, generated, overlay }
package struct NativeProvenanceSegment: Codable, Equatable, Sendable {
    package let output: NativeSpanRecord
    package let inputs: [NativeOriginSpan]
    package let kind: NativeProvenanceKind
    package let rule: String
    package let adapterVersion: String
    package let exactByteCopy: Bool
}
package struct NativeProvenanceMap: Codable, Equatable, Sendable {
    package let format: Int
    package let outputDigest: String
    package let segments: [NativeProvenanceSegment]
    package static func identity(_ snapshot: NativeSourceSnapshot, adapterVersion: String) -> Self {
        let span = NativeByteSpan(unchecked: 0, snapshot.source.count)
        let segments: [NativeProvenanceSegment] = snapshot.source.count == 0 ? [] : [
            .init(output: .init(span), inputs: [.init(snapshot, span: span)], kind: .source,
                rule: "nativeIdentity", adapterVersion: adapterVersion, exactByteCopy: true)]
        return .init(format: 1, outputDigest: snapshot.source.digest.hex, segments: segments)
    }
    package func verify(output: NativeByteSource, archives: [NativeSourceSnapshot], cancellation: NativeCancellation? = nil) throws {
        guard format == 1, outputDigest == output.digest.hex, Set(archives.map { $0.record.id }).count == archives.count else {
            throw NativeImportFailure.invalidProvenance
        }
        var cursor = 0
        for segment in segments {
            try storeCheckpoint(cancellation)
            let span = try segment.output.span
            guard span.lower == cursor, span.count > 0, span.upper <= output.count,
                  !segment.rule.isEmpty, !segment.adapterVersion.isEmpty, !segment.inputs.isEmpty else { throw NativeImportFailure.invalidProvenance }
            for input in segment.inputs {
                guard let archive = archives.first(where: { $0.record.id == input.sourceID }),
                      archive.record.digest == input.sourceDigest, Data(archive.record.originPath.utf8) == Data(input.sourcePath.utf8),
                      input.span.lower >= 0, input.span.upper >= input.span.lower, input.span.upper <= archive.source.count else {
                    throw NativeImportFailure.invalidProvenance
                }
            }
            if segment.exactByteCopy {
                guard segment.inputs.count == 1, let archive = archives.first(where: { $0.record.id == segment.inputs[0].sourceID }),
                      try output.data(in: span) == archive.source.data(in: segment.inputs[0].span.span) else { throw NativeImportFailure.invalidProvenance }
            }
            cursor = span.upper
        }
        guard cursor == output.count else { throw NativeImportFailure.invalidProvenance }
    }
    func applying(patches: [NativeEditPatch], output: NativeByteSource, payload: NativeSourceSnapshot,
                  generatedInputs: [NativeOriginSpan] = [],
                  rule: String, adapterVersion: String, cancellation: NativeCancellation?) throws -> Self {
        var result: [NativeProvenanceSegment] = [], oldCursor = 0, newCursor = 0
        func unchanged(_ start: Int, _ end: Int) throws {
            guard end >= start else { throw NativeImportFailure.invalidProvenance }
            for segment in segments {
                try storeCheckpoint(cancellation)
                let lo = max(start, segment.output.lower), hi = min(end, segment.output.upper)
                if lo >= hi { continue }
                let inputs = segment.inputs.map { input -> NativeOriginSpan in
                    if segment.exactByteCopy {
                        return .init(sourceID: input.sourceID, sourceDigest: input.sourceDigest, sourcePath: input.sourcePath,
                            inputPointer: input.inputPointer, span: .init(input.span.lower + lo - segment.output.lower,
                                input.span.lower + hi - segment.output.lower))
                    }
                    return input
                }
                let length = hi - lo
                result.append(.init(output: .init(newCursor, newCursor + length), inputs: inputs, kind: segment.kind,
                    rule: segment.rule, adapterVersion: segment.adapterVersion, exactByteCopy: segment.exactByteCopy))
                newCursor += length
            }
        }
        for patch in patches {
            try unchanged(oldCursor, patch.oldSpan.lower)
            if !patch.replacement.isEmpty {
                // A structural patch may add punctuation. Keep its payload origin and all replaced input origins.
                var inputs = [NativeOriginSpan(payload, span: .init(unchecked: 0, payload.source.count))]
                inputs += generatedInputs
                inputs += segments.filter { $0.output.lower < patch.oldSpan.upper && patch.oldSpan.lower < $0.output.upper }.flatMap(\.inputs)
                result.append(.init(output: .init(newCursor, newCursor + patch.replacement.count), inputs: inputs,
                    kind: .overlay, rule: rule, adapterVersion: adapterVersion, exactByteCopy: false))
                newCursor += patch.replacement.count
            }
            oldCursor = patch.oldSpan.upper
        }
        let originalCount = segments.last?.output.upper ?? 0
        try unchanged(oldCursor, originalCount)
        guard newCursor == output.count else { throw NativeImportFailure.invalidProvenance }
        return .init(format: 1, outputDigest: output.digest.hex, segments: result)
    }
}
struct NativeGeneratedBuilder {
    var bytes = Data()
    var segments: [NativeProvenanceSegment] = []
    let source: NativeSourceSnapshot
    let adapterVersion: String
    mutating func append(_ data: Data, input: NativeByteSpan, pointer: String?, rule: String, exact: Bool) {
        if data.isEmpty { return }
        let start = bytes.count; bytes.append(data)
        segments.append(.init(output: .init(start, bytes.count), inputs: [.init(source, span: input, pointer: pointer)],
            kind: .generated, rule: rule, adapterVersion: adapterVersion, exactByteCopy: exact))
    }
    mutating func syntax(_ string: String, input: NativeByteSpan, pointer: String?, rule: String) {
        append(Data(string.utf8), input: input, pointer: pointer, rule: rule, exact: false)
    }
    func finish() -> (NativeByteSource, NativeProvenanceMap) {
        let output = NativeByteSource(bytes)
        return (output, .init(format: 1, outputDigest: output.digest.hex, segments: segments))
    }
}
package struct NativeLegacyIdentityRecord: Codable, Equatable, Sendable {
    package let originalIDToken: Data
    package let originalRevisionToken: Data
    package let sourceDigest: String
    package let credentialReferenceTokens: [Data]
    package let state: String
}
package struct NativeOverlayMetadataRecord: Codable, Equatable, Sendable {
    package let id: UUID
    package let kind: String
    package let order: Int
    package let enabled: Bool
    package let definitionDigest: String
    package let sourceDigest: String
    package let impacts: [String]
}
package struct NativeDocumentContext: Codable, Equatable, Sendable {
    package let format: Int
    package let adapterVersion: String
    package let sourceArchives: [NativeSourceArchiveRecord]
    package let provenanceDigest: String
    package let provenanceFile: String?
    package let legacy: NativeLegacyIdentityRecord?
    package let workDirectorySelection: NativeWorkDirectoryRecord?
    package let assetReferences: [NativeAssetReferenceRecord]
    package let overlays: [NativeOverlayMetadataRecord]
    package let candidateVectorDigest: String?
    package init(adapterVersion: String, sourceArchives: [NativeSourceArchiveRecord], provenanceDigest: String,
        provenanceFile: String? = nil, legacy: NativeLegacyIdentityRecord? = nil,
        workDirectorySelection: NativeWorkDirectoryRecord? = nil, assetReferences: [NativeAssetReferenceRecord] = [],
        overlays: [NativeOverlayMetadataRecord] = [], candidateVectorDigest: String? = nil) {
        format = 1; self.adapterVersion = adapterVersion; self.sourceArchives = sourceArchives
        self.provenanceDigest = provenanceDigest; self.provenanceFile = provenanceFile; self.legacy = legacy
        self.workDirectorySelection = workDirectorySelection; self.assetReferences = assetReferences
        self.overlays = overlays; self.candidateVectorDigest = candidateVectorDigest
    }
    private enum CodingKeys: String, CodingKey {
        case format, adapterVersion, sourceArchives, provenanceDigest, provenanceFile, legacy
        case workDirectorySelection, assetReferences, overlays, candidateVectorDigest
    }
    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(Int.self, forKey: .format); adapterVersion = try c.decode(String.self, forKey: .adapterVersion)
        sourceArchives = try c.decode([NativeSourceArchiveRecord].self, forKey: .sourceArchives)
        provenanceDigest = try c.decode(String.self, forKey: .provenanceDigest)
        provenanceFile = try c.decodeIfPresent(String.self, forKey: .provenanceFile)
        legacy = try c.decodeIfPresent(NativeLegacyIdentityRecord.self, forKey: .legacy)
        workDirectorySelection = try c.decodeIfPresent(NativeWorkDirectoryRecord.self, forKey: .workDirectorySelection)
        assetReferences = try c.decode([NativeAssetReferenceRecord].self, forKey: .assetReferences)
        overlays = try c.decode([NativeOverlayMetadataRecord].self, forKey: .overlays)
        candidateVectorDigest = try c.decodeIfPresent(String.self, forKey: .candidateVectorDigest)
        try verify()
    }
    func verify() throws {
        guard format == 1, !adapterVersion.isEmpty, nativeValidHex(provenanceDigest, count: 64),
              candidateVectorDigest.map({ nativeValidHex($0, count: 64) }) ?? true,
              Set(sourceArchives.map(\.id)).count == sourceArchives.count,
              Set(assetReferences.map(\.id)).count == assetReferences.count, Set(overlays.map(\.id)).count == overlays.count,
              sourceArchives.allSatisfy({ $0.byteCount >= 0 && nativeValidHex($0.digest, count: 64) && !$0.originPath.isEmpty && $0.verification == "callerVerifiedNonSecret" }) else {
            throw NativeStoreFailure.invalidMetadata
        }
    }
}
func nativeValidHex(_ value: String, count: Int) -> Bool {
    let bytes = value.utf8; return bytes.count == count && bytes.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}
package enum NativeImportFailure: Error, LocalizedError, Sendable, Equatable {
    case unverifiedSource, invalidSource(String), invalidProvenance, unsupportedLegacyVersion
    case invalidLegacyShape(String), staleVector, duplicateLayer, invalidLayerOrder, impactRequired
    case copyDestinationExists, invalidAuthorization, unavailable(String)

    package var errorDescription: String? {
        switch self {
        case .unverifiedSource:
            return "來源檔案尚未完成安全性與非密鑰驗證；原設定檔未修改。"
        case .invalidSource(let detail):
            return "匯入來源內容無效（\(detail)）；原設定檔未修改。"
        case .invalidProvenance:
            return "來源溯源紀錄無效或與原檔不符；原設定檔未修改。"
        case .unsupportedLegacyVersion:
            return "不支援此舊版設定格式版本；原設定檔未修改。"
        case .invalidLegacyShape(let detail):
            return "舊版設定結構無法解析（\(detail)）；原設定檔未修改。"
        case .staleVector:
            return "文件所記錄的核心／表單結構版本與目前核心組合不一致，或工作目錄基準已變更；請保存文件或重新載入後再試。"
        case .duplicateLayer:
            return "偵測到重複的覆寫層或修補識別碼；原設定檔未修改。"
        case .invalidLayerOrder:
            return "覆寫層順序不符合階段規則；原設定檔未修改。"
        case .impactRequired:
            return "啟用的覆寫層必須聲明影響範圍；原設定檔未修改。"
        case .copyDestinationExists:
            return "目標檔案已存在，拒絕覆蓋；原檔案已保留。"
        case .invalidAuthorization:
            return "資源或輸出路徑授權無效；原設定檔未修改。"
        case .unavailable(let detail):
            return "匯入或覆寫功能暫時不可用（\(detail)）。"
        }
    }
}
