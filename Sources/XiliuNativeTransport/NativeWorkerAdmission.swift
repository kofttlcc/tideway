import Foundation

// Private full-native worker binding. Source/effective bytes and each explicit
// patch remain separate; resources preserve the original native path/role.
// This envelope grants no root, notification, shell, key or network effect.
package struct NativeWorkerAdmission: Codable, Sendable {
 package var version=1
 package let compositionDigest,profileDigest,backendProfile:String
 package let source:Data,sourceDigest,effectiveDigest:String
 package let overlays:[NativeWorkerOverlay]
 package let resources:[NativeWorkerResourceBinding]
 package static func unchanged(_ bytes:Data,profile:NativeWorkerProfile,resources:[NativeWorkerResourceBinding]=[]) -> Self {
  .init(compositionDigest:profile.compositionDigest,profileDigest:profile.digest,backendProfile:profile.id,
        source:bytes,sourceDigest:NativeWire.digest(bytes),effectiveDigest:NativeWire.digest(bytes),overlays:[],resources:resources)
 }
}
package struct NativeWorkerOverlay: Codable, Sendable {package let digest:String;package let operations:[NativeWorkerPatch]}
package struct NativeWorkerPatch: Codable, Sendable {package let op,path:String;package let value:NativeWorkerJSONValue?}
package indirect enum NativeWorkerJSONValue: Codable, Sendable {
 case null,bool(Bool),number(Decimal),string(String),array([Self]),object([String:Self])
 package init(from decoder:any Decoder)throws{let c=try decoder.singleValueContainer();if c.decodeNil(){self = .null}
  else if let v=try? c.decode(Bool.self){self = .bool(v)}else if let v=try? c.decode(Decimal.self){self = .number(v)}else if let v=try? c.decode(String.self){self = .string(v)}else if let v=try? c.decode([Self].self){self = .array(v)}else{self = .object(try c.decode([String:Self].self))}}
 package func encode(to encoder:any Encoder)throws{var c=encoder.singleValueContainer();switch self{case .null:try c.encodeNil();case .bool(let v):try c.encode(v);case .number(let v):try c.encode(v);case .string(let v):try c.encode(v);case .array(let v):try c.encode(v);case .object(let v):try c.encode(v)}}
}
package struct NativeWorkerResourceBinding: Codable, Sendable {
 package let pointer,nativePath,policyID,locationRole,disposition:String
 package let device,inode:UInt64
 package let bytes:Int64
 package let sha256:String
 package let files:[NativeWorkerDirectoryFile]?
}
package struct NativeWorkerDirectoryFile: Codable, Sendable {
 package let path:String
 package let device,inode:UInt64
 package let bytes:Int64
 package let sha256:String
}
