import Foundation
import TidewayNativeDocument
import TidewayNativeTransport

// Explicit user-selected artifact payload. Full bytes live only in the
// authenticated encrypted file chosen by the user and in the unlocked view.
// It reuses NativeDataBackup's envelope/KDF and NativeDataFileIO's no-follow,
// non-overwrite IO. It is never sent to the automatic Logbook/artifact queue.
struct NativeSelectedToolOutput: Codable, Sendable {
    let format: Int
    let result: NativeToolResult
    let output: NativeToolOutput
    let bytes: Data
    let sha256: String
    init(result: NativeToolResult, output: NativeToolOutput, bytes: Data) throws {
        format=1;self.result=result;self.output=output;self.bytes=bytes;sha256=NativeWire.digest(bytes)
        try validate()
    }
    static func eligible(result:NativeToolResult,output:NativeToolOutput) ->Bool {
        // Privacy masking also covers ordinary API/password credentials. That
        // flag alone is not a private-key classification. Only configuration
        // stdout may use its credential-only encrypted path; material assets
        // and all key-generating kinds remain outside this artifact format.
        !result.kind.sensitive && !result.inputs.contains {$0.role == "sensitive-asset"}
            && (!result.sensitive || result.kind.configuration && output.id == "stdout" && !output.binary)
    }
    private func rejectKeyMaterialConfiguration() throws {
        guard result.kind.configuration,output.id == "stdout",!output.binary else{return}
        guard let document=NativeDocumentParser.parse(.init(bytes)).document else {
            throw NativeObservationFailure(.ownershipMismatch,"selected configuration cannot be classified")
        }
        let excluded:Set<String>=["private_key","private_key_path","key","key_path","client_key","client_key_path",
            "static_key","static_key_path","mca_key","mca_key_path","origin_ca_key","ech_key","ech_keys",
            "pre_shared_key","mesh_psk","mesh_psk_file","auth_key"]
        // Classify member names without decoding or copying their values.
        guard !document.members.contains(where: {member in
            member.key.scalarProjection.map {excluded.contains($0.lowercased())} ?? true
        }) else {throw NativeObservationFailure(.ownershipMismatch,"selected configuration contains excluded key material fields")}
        for marker in ["-----BEGIN PRIVATE KEY","-----BEGIN RSA PRIVATE KEY","-----BEGIN EC PRIVATE KEY",
            "-----BEGIN OPENSSH PRIVATE KEY","-----BEGIN ECH KEYS"] {
            guard bytes.range(of:Data(marker.utf8))==nil else {
                throw NativeObservationFailure(.ownershipMismatch,"selected configuration contains excluded key material marker")
            }
        }
    }
    func validate() throws {
        guard format==1, Self.eligible(result:result,output:output), result.completed,
              result.outputs.contains(output), output.complete, output.byteCount==bytes.count,
              bytes.count<=NativeToolLimits.output, NativeSavedObservation.digest(sha256) != nil,
              sha256==NativeWire.digest(bytes), output.sha256==sha256 || result.sensitive && output.sha256==nil,
              NativeSavedObservation.digest(result.invocationDigest) != nil else {
            throw NativeObservationFailure(.ownershipMismatch,"selected native output identity or excluded secret material")
        }
        try rejectKeyMaterialConfiguration()
    }
    func encrypted(password:String) throws ->Data {
        try validate()
        return try NativeDataBackup.encryptBytes(NativeWire.canonical(self),password:password,purpose:.selectedToolOutput)
    }
    static func open(_ encrypted:Data,password:String) throws ->Self {
        let raw=try NativeDataBackup.decryptBytes(encrypted,password:password,purpose:.selectedToolOutput)
        let value=try JSONDecoder().decode(Self.self,from:raw)
        guard try NativeWire.canonical(value)==raw else {throw NativeObservationFailure(.ownershipMismatch,"selected native output canonical payload")}
        try value.validate();return value
    }
    var readableValue: String {
        if result.kind == .uuid, output.id=="stdout", bytes.count<=128,
           let value=String(data:bytes,encoding:.utf8),let uuid=UUID(uuidString:value.trimmingCharacters(in:.whitespacesAndNewlines)) {
            return uuid.uuidString
        }
        return output.binary ? bytes.prefix(256).map {String(format:"%02x",$0)}.joined(separator:" ") : String(decoding:bytes.prefix(NativeToolLimits.page),as:UTF8.self)
    }
}
