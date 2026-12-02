import Foundation
import Security
import Network

package enum NativeAPITLS {
    package static func validate(_ options: NativeAPIConnectionOptions) throws {
        let name=options.serverName
        guard !name.isEmpty,name.utf8.count<=253,!name.contains("/"),!name.contains("@"),!name.contains("\\"),
              !name.unicodeScalars.contains(where:{$0.value<33 || $0.value==127}),
              options.publicAnchors.count<=8,options.publicAnchors.reduce(0,{$0+$1.count})<=24*1024,
              options.clientIdentityReference.map({$0.count<=4096}) ?? true else{
            throw NativeRuntimeFailure("tlsConfigurationInvalid","TLS 驗證名稱／公開憑證設定不符；不忽略信任或名稱錯誤")
        }
        for bytes in options.publicAnchors {
            guard SecCertificateCreateWithData(nil,bytes as CFData) != nil else{throw NativeRuntimeFailure("publicCertificateInvalid","公開憑證須為有效 X.509 DER；不接受金鑰材料")}
        }
    }
    static func configure(_ options: NativeAPIConnectionOptions, queue: DispatchQueue) throws -> NWProtocolTLS.Options {
        try validate(options)
        let tls=NWProtocolTLS.Options()
        options.serverName.withCString {sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions,$0)}
        sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions,"http/1.1")
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions,{_,trust,complete in
            let value=sec_trust_copy_ref(trust).takeRetainedValue()
            complete(evaluate(value,options:options))
        },queue)
        return tls
    }
    private struct SendableSecIdentity: @unchecked Sendable {
        let value: sec_identity_t?
    }
    private final class NativeTLSChallengeBox: @unchecked Sendable {
        let queue: DispatchQueue
        let reference: Data
        let complete: (sec_identity_t?) -> Void
        init(queue: DispatchQueue, reference: Data, complete: @escaping (sec_identity_t?) -> Void) {
            self.queue = queue
            self.reference = reference
            self.complete = complete
        }
        func resolve() -> SendableSecIdentity {
            var item: CFTypeRef?
            guard SecItemCopyMatching([kSecValuePersistentRef: reference, kSecReturnRef: true] as CFDictionary, &item) == errSecSuccess,
                  let item, CFGetTypeID(item) == SecIdentityGetTypeID() else {
                return .init(value: nil)
            }
            return .init(value: sec_identity_create(unsafeBitCast(item, to: SecIdentity.self)))
        }
        func finish(_ identity: SendableSecIdentity) {
            queue.async { [self] in complete(identity.value) }
        }
    }
    // A certificate request occurs before TLS .ready. Never install a local
    // identity in advance: check the accepted TCP tuple at the challenge and
    // again immediately before allowing the platform to use the selected one.
    static func installIdentityChallenge(_ options:NativeAPIConnectionOptions,on tls:NWProtocolTLS.Options,queue:DispatchQueue,
                                         authorize:@escaping @Sendable () async -> Bool) {
        sec_protocol_options_set_challenge_block(tls.securityProtocolOptions,{_,complete in
            guard let reference=options.clientIdentityReference else{complete(nil);return}
            let box=NativeTLSChallengeBox(queue:queue,reference:reference,complete:complete)
            Task {
                guard await authorize() else{box.finish(.init(value:nil));return}
                let resolved=box.resolve()
                guard await authorize() else{box.finish(.init(value:nil));return}
                box.finish(resolved)
            }
        },queue)
    }
    // Non-material mocks can verify this ordering without a Keychain lookup or
    // any identity/private-key operation. Production supplies the resolver above.
    package static func authorizedIdentity(authorize:()->Bool,resolve:()->sec_identity_t?)->sec_identity_t? {
        guard authorize() else{return nil}
        let identity=resolve()
        guard authorize() else{return nil}
        return identity
    }
    package static func evaluate(_ trust: SecTrust, options: NativeAPIConnectionOptions) -> Bool {
        guard (try? validate(options)) != nil else{return false}
        let name=options.serverName.split(separator:"%",maxSplits:1).first.map(String.init) ?? options.serverName
        guard SecTrustSetPolicies(trust,SecPolicyCreateSSL(true,name as CFString))==errSecSuccess else{return false}
        if !options.publicAnchors.isEmpty {
            let anchors=options.publicAnchors.compactMap{SecCertificateCreateWithData(nil,$0 as CFData)}
            guard anchors.count==options.publicAnchors.count,SecTrustSetAnchorCertificates(trust,anchors as CFArray)==errSecSuccess,
                  SecTrustSetAnchorCertificatesOnly(trust,false)==errSecSuccess else{return false}
        }
        var error:CFError?
        return SecTrustEvaluateWithError(trust,&error)
    }
}
