import Foundation
import CryptoKit

struct NativeOperationFingerprint {
    private var hash = SHA256()
    mutating func feed(_ bytes: Data) {
        hash.update(data: Data("\(bytes.count):".utf8))
        bytes.withUnsafeBytes { hash.update(bufferPointer: $0) }
    }
    mutating func feed(_ text: String) { feed(Data(text.utf8)) }
    mutating func feed(_ ref: NativeNodeReference) {
        feed(ref.documentID.uuidString); feed(String(ref.sourceGeneration)); feed(ref.sourceDigest.hex)
        feed(String(ref.entryOrElementID)); feed(ref.ancestorEntryIDs.map(String.init).joined(separator: ","))
        feed(String(ref.occurrenceAtGeneration)); feed(ref.expectedValueDigest.hex)
    }
    mutating func feed(_ token: NativeRevisionToken) {
        feed(token.documentID.uuidString); feed(String(token.savedRevision)); feed(String(token.draftGeneration))
        feed(String(token.identityGeneration)); feed(token.baseSourceDigest.hex); feed(token.draftSourceDigest.hex)
        feed(token.sidecarDigest.hex); feed(token.assetBaseDigest.hex)
    }
    mutating func feed(_ edit: NativeEdit) {
        switch edit {
        case let .replaceValue(ref, token): feed("replaceValue"); feed(ref); feed(token)
        case let .insertMember(parent, member, before, duplicate):
            feed("insertMember"); feed(parent); feed(member.keyToken); feed(member.valueToken)
            feed(before.map(String.init) ?? "append"); feed(duplicate ? "duplicate" : "unique")
        case let .insertMembers(parent, members):
            feed("insertMembers");feed(parent);feed(String(members.count))
            for member in members{feed(member.keyToken);feed(member.valueToken)}
        case let .mutateMembers(parent, ids, members):
            feed("mutateMembers");feed(parent);feed(ids.map(String.init).joined(separator:","));feed(String(members.count))
            for member in members{feed(member.keyToken);feed(member.valueToken)}
        case let .removeMember(ref): feed("removeMember"); feed(ref)
        case let .renameMember(ref, key): feed("renameMember"); feed(ref); feed(key)
        case let .insertElement(parent, token, before):
            feed("insertElement"); feed(parent); feed(token); feed(before.map(String.init) ?? "append")
        case let .removeElement(ref): feed("removeElement"); feed(ref)
        case let .mutateElements(parent, ids, tokens):
            feed("mutateElements"); feed(parent); feed(ids.map(String.init).joined(separator: ",")); feed(String(tokens.count))
            for token in tokens { feed(token) }
        case let .moveElement(ref, position): feed("moveElement"); feed(ref); feed(String(position))
        case let .reorderMembers(parent, ids):
            feed("reorderMembers"); feed(parent); feed(ids.map(String.init).joined(separator: ","))
        case let .switchType(parent, branch):
            feed("switchType"); feed(parent); feed(branch.classificationID); feed(branch.discriminator); feed(branch.newTypeToken)
            feed(branch.retainedMemberIDs.map(String.init).joined(separator: ","))
            feed(branch.archivedMemberIDs.map(String.init).joined(separator: ","))
            feed(String(branch.newMembers.count))
            for member in branch.newMembers { feed(member.keyToken); feed(member.valueToken) }
            feed(String(branch.missingRequiredKeys.count))
            for key in branch.missingRequiredKeys { feed(key.codePoints.map(String.init).joined(separator: ",")) }
        }
    }
    mutating func finish() -> NativeDigest {
        NativeDigest(hex: hash.finalize().map { String(format: "%02x", $0) }.joined())
    }
    static func structured(_ edits: [NativeEdit], expected: NativeRevisionToken) -> NativeDigest {
        var value = Self(); value.feed("structured-v1"); value.feed(expected); value.feed(String(edits.count))
        for edit in edits { value.feed(edit) }
        return value.finish()
    }
    static func raw(_ bytes: Data, expected: NativeRevisionToken) -> NativeDigest {
        var value = Self(); value.feed("raw-v1"); value.feed(expected); value.feed(bytes); return value.finish()
    }
    static func classification(_ keys: [NativeKeyIdentity], id: String, expected: NativeRevisionToken) -> NativeDigest {
        var value = Self(); value.feed("classification-v1"); value.feed(expected); value.feed(id)
        value.feed(String(keys.count))
        for key in keys { value.feed(key.codePoints.map(String.init).joined(separator: ",")) }
        return value.finish()
    }
}
