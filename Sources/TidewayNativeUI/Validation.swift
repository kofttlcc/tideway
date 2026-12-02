import Foundation
import TidewayNativeDocument
import TidewayNativeValidation

package struct TidewaySchemaDiagnostic: Equatable, Sendable {
    package let isError: Bool
    package let span: NativeByteSpan
    package let message: String
    package let instancePointer: String
}

package extension NativeEditorController {
    nonisolated static var fixedSchemaSHA256: String { NativeValidationSchemaPin.fixed.schemaSHA256 }
    nonisolated static var fixedSchemaByteCount: Int { NativeValidationSchemaPin.fixed.schemaByteCount }
    var preparedValidationSchemaSHA256: String? { validationContext?.pin.schemaSHA256 }
    func prepareCallerSchemaForTesting(_ schemaBytes: Data) async throws {
        let pin = NativeValidationSchemaPin.callerSchema(schemaBytes)
        validationContext = try await Task.detached {
            try NativeValidationContext.prepare(schemaBytes: schemaBytes, pin: pin, catalogProjectionBytes: nil)
        }.value
    }

    var currentValidationReport: NativeValidationReport? {
        guard let report=validationReport,let snapshot,let context=validationContext,
              report.isCurrent(for:snapshot,context:context,policy:validationPolicy) else{return nil}
        return report
    }
    func prepareSchemaValidation(schemaBytes: Data, coreTag: String = "sing-box",
                                 budget: NativeValidationBudget = .standard,
                                 cancellation: NativeCancellation? = nil) async throws {
        validationEpoch &+= 1; let epoch = validationEpoch
        validationCancellation?.cancel(); validationReport = nil; validationContext = nil
        validationRunning = false; validationPreparing = true
        let control = cancellation ?? NativeCancellation(); validationCancellation = control
        validationStatus = "準備固定 schema"
        do {
            let resolvedTag = coreTag.isEmpty ? "sing-box" : coreTag
            let pin: NativeValidationSchemaPin = NativeDigest.hash(schemaBytes).hex == Self.fixedSchemaSHA256
                ? .fixed
                : .bundleSchema(schemaBytes, coreTag: resolvedTag)
            let context = try await Task.detached {
                try NativeValidationContext.prepare(
                    schemaBytes: schemaBytes,
                    pin: pin,
                    catalogProjectionBytes: nil,
                    budget: budget,
                    cancellation: control
                )
            }.value
            guard epoch == validationEpoch else { throw NativeUIFailure.stale }
            if Task.isCancelled { control.cancel() }
            guard !control.isCancelled else { throw NativeValidationFailure.cancelled }
            validationPreparing = false; validationCancellation = nil
            validationContext = context; validationStatus = "固定 schema 已準備；目前草稿尚未驗證"
            record("accepted schema validation context prepared")
        } catch {
            if epoch == validationEpoch {
                validationStatus = "驗證資料無法準備：" + String(describing: error)
                validationContext = nil; validationReport = nil; validationRunning = false
                validationPreparing = false; validationCancellation = nil
            }
            throw error
        }
    }
    func invalidateValidation(){
        validationEpoch &+= 1;validationCancellation?.cancel();validationCancellation=nil
        validationRunning=false;validationPreparing=false;validationReport=nil
        validationStatus="草稿已更新，尚未驗證此完整 revision"
    }
    func cancelValidation(){validationCancellation?.cancel();record("cancel current local validation request")}
    func validateCurrent(budget: NativeValidationBudget = .standard,cancellation: NativeCancellation? = nil,
                         beforePublish: (@Sendable () async -> Void)? = nil) async throws {
        guard let source=snapshot,let context=validationContext else{throw NativeUIFailure.catalog("固定驗證資料未準備，不能沿用舊報告。")}
        validationEpoch &+= 1;let epoch=validationEpoch
        validationCancellation?.cancel();let control=cancellation ?? NativeCancellation()
        validationCancellation=control;validationRunning=true;validationReport=nil
        validationStatus="正在驗證目前草稿；核心與套用仍未驗證"
        let policy=validationPolicy
        var report=await Task.detached {await NativeValidation.evaluate(source,context:context,policy:policy,budget:budget,cancellation:control)}.value
        if let beforePublish{await beforePublish()}
        guard epoch==validationEpoch else{record("discard late validation request by epoch");return}
        if Task.isCancelled{control.cancel()}
        if control.isCancelled,report.state != .cancelled {
            // Use the accepted evaluator's cancelled terminal report. A late
            // click cannot turn an already computed result into visible green.
            report=await NativeValidation.evaluate(source,context:context,policy:policy,budget:budget,cancellation:control)
        }
        guard epoch==validationEpoch,let activeContext=validationContext,activeContext.digest==context.digest else {
            record("discard obsolete cancellation terminal after final await/context fence");return
        }
        validationRunning=false;validationCancellation=nil
        guard let latest=snapshot,report.isCurrent(for:latest,context:context,policy:validationPolicy) else {
            validationReport=nil;validationStatus="已丟棄過期驗證結果；請驗證目前草稿"
            record("discard late report by full revision/source/context/policy identity");return
        }
        validationReport=report;validationStatus=validationSummary(report)
        record("current local validation report "+report.state.rawValue+"; coreChecked=false; canApply=false")
    }
    func validationSummary(_ report: NativeValidationReport) -> String {
        switch report.state {
        case .conforms:
            let other=report.diagnostics.filter{$0.evidenceKind != .schema}.count
            return "schema 符合；仍有 \(other) 項其他診斷，核心與套用未驗證"
        case .doesNotConform:return "schema 未符合；依精確位置與分支補齊或修正草稿"
        case .indeterminate:return "schema／文件歧義尚不能判定；原稿保留"
        case .syntaxUnavailable:return "目前原文沒有可用 CST；保留語法診斷，未沿用舊報告"
        case .resourceUnavailable:return "本次驗證資源不足；未判定為配置違規"
        case .cancelled:return "本次驗證已取消；未判定為配置違規"
        }
    }

    func evaluateEphemeralSchema(bytes: Data, schemaBytes: Data?) async -> [TidewaySchemaDiagnostic] {
        let context: NativeValidationContext?
        if let existing = validationContext {
            context = existing
        } else if let cached = schemaOnlyValidationContext {
            context = cached
        } else if let schemaBytes {
            let prepared = try? await Task.detached {
                let pin: NativeValidationSchemaPin = NativeDigest.hash(schemaBytes).hex == Self.fixedSchemaSHA256
                    ? .fixed
                    : .callerSchema(schemaBytes)
                return try NativeValidationContext.prepare(schemaBytes: schemaBytes, pin: pin, catalogProjectionBytes: nil)
            }.value
            if let prepared {
                schemaOnlyValidationContext = prepared
            }
            context = prepared
        } else {
            context = nil
        }

        guard let context else { return [] }
        let policy = validationPolicy
        let report = await Task.detached {
            let session = NativeDocumentSession(source: NativeByteSource(bytes))
            let ephemeralSnapshot = await session.snapshot()
            return await NativeValidation.evaluate(ephemeralSnapshot, context: context, policy: policy)
        }.value

        return report.diagnostics
            .filter { $0.severity != .information }
            .map { diag in
                var msg = diag.message
                if let missing = diag.missingProperty?.scalarProjection {
                    msg += "（缺少必要欄位：\(missing)）"
                }
                return TidewaySchemaDiagnostic(
                    isError: diag.severity == .error,
                    span: diag.span,
                    message: msg,
                    instancePointer: diag.instancePointer
                )
            }
    }
}
