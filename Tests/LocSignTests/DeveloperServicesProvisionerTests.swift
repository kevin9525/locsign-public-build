import XCTest
@testable import LocSign

final class DeveloperServicesProvisionerTests: XCTestCase {
    private let fixtureProfileExpiry = Date(timeIntervalSince1970: 4_070_908_800)

    func testRemoteProfileAtOrBelowMinimumIsSkippedBeforeCreation() async throws {
        for minimum in [fixtureProfileExpiry, fixtureProfileExpiry.addingTimeInterval(1)] {
            let fixture = try setup(cached: true, failProfile: true)
            do {
                _ = try await run(fixture, minimumProfileExpiry: minimum)
                XCTFail("Old listed profile accepted as a renewal")
            } catch { XCTAssertEqual(error as? DeveloperServicesError, .rejected(503)) }
            let mutations = await fixture.gateway.mutations
            XCTAssertEqual(mutations, ["profile:bundle:cert:device"])
        }
    }

    func testCreatedProfileAtOrBelowMinimumIsRejectedAndPendingIdentityIsRetained() async throws {
        for minimum in [fixtureProfileExpiry, fixtureProfileExpiry.addingTimeInterval(1)] {
            let fixture = try setup(cached: true, missingProfile: true)
            do {
                _ = try await run(fixture, minimumProfileExpiry: minimum)
                XCTFail("Old created profile accepted as a renewal")
            } catch ProvisioningError.materialInvalid(_) {}
            let saved = try await fixture.store.loadPending()
            XCTAssertEqual(saved?.privateKeyPEM, try data("test-key", "pem"))
            XCTAssertEqual(saved?.certificate?.id, "cert")
            let mutations = await fixture.gateway.mutations
            XCTAssertEqual(mutations, ["profile:bundle:cert:device"])
        }
    }

    func testProfileConflictCannotRecoverOldProfileOrRepeatCreation() async throws {
        for minimum in [fixtureProfileExpiry, fixtureProfileExpiry.addingTimeInterval(1)] {
            let fixture = try setup(cached: true, missingProfile: true)
            await fixture.gateway.setProfileConflict(availableAfterConflict: true, reason: .profileRejected(409, .existingProfile))
            do {
                _ = try await run(fixture, minimumProfileExpiry: minimum)
                XCTFail("Old profile accepted after create conflict")
            } catch {
                XCTAssertEqual(error as? DeveloperServicesFailure, .init(step: .createProfile, reason: .profileRejected(409, .existingProfile)))
            }
            let reads = await fixture.gateway.profileReads
            let mutations = await fixture.gateway.mutations
            let saved = try await fixture.store.loadPending()
            XCTAssertEqual(reads, 2)
            XCTAssertEqual(mutations, ["profile:bundle:cert:device"])
            XCTAssertEqual(saved?.privateKeyPEM, try data("test-key", "pem"))
            XCTAssertEqual(saved?.certificate?.id, "cert")
        }
    }

    func testNilOrEarlierMinimumKeepsRemoteProfileReuseWithoutMutation() async throws {
        let minimums: [Date?] = [nil, fixtureProfileExpiry.addingTimeInterval(-1)]
        for minimum in minimums {
            let fixture = try setup(cached: true)
            let material = try await run(fixture, minimumProfileExpiry: minimum)
            XCTAssertEqual(material.profileData, try data("profile-valid", "mobileprovision"))
            XCTAssertEqual(material.profileExpiry, fixtureProfileExpiry)
            let mutations = await fixture.gateway.mutations
            XCTAssertEqual(mutations, [])
        }
    }

    func testCreatedProfileStrictlyAfterMinimumIsAccepted() async throws {
        let fixture = try setup(cached: true, missingProfile: true)
        let material = try await run(fixture, minimumProfileExpiry: fixtureProfileExpiry.addingTimeInterval(-1))
        XCTAssertEqual(material.profileData, try data("profile-valid", "mobileprovision"))
        XCTAssertEqual(material.profileExpiry, fixtureProfileExpiry)
    }

    func testProfileConflictCanRecoverProfileStrictlyAfterMinimum() async throws {
        let fixture = try setup(cached: true, missingProfile: true)
        await fixture.gateway.setProfileConflict(availableAfterConflict: true)
        let material = try await run(fixture, minimumProfileExpiry: fixtureProfileExpiry.addingTimeInterval(-1))
        XCTAssertEqual(material.profileData, try data("profile-valid", "mobileprovision"))
        XCTAssertEqual(material.profileExpiry, fixtureProfileExpiry)
        let reads = await fixture.gateway.profileReads
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(mutations, ["profile:bundle:cert:device"])
    }

    func testFailedProfileRequeryPreservesClassifiedCreationRejection() async throws {
        let fixture = try setup(cached: true, missingProfile: true)
        await fixture.gateway.setProfileConflict(availableAfterConflict: false, reason: .profileRejected(409, .existingProfile))
        await fixture.gateway.setProfileRequeryError(DeveloperServicesError.network)
        do { _ = try await run(fixture); XCTFail("Conflict ignored") }
        catch { XCTAssertEqual(error as? DeveloperServicesFailure, .init(step: .createProfile, reason: .profileRejected(409, .existingProfile))) }
        let reads = await fixture.gateway.profileReads
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(mutations, ["profile:bundle:cert:device"])
    }

    func testUnauthorizedProfileRequeryRequestsLoginWithoutAnotherCreation() async throws {
        let fixture = try setup(cached: true, missingProfile: true)
        let failure = DeveloperServicesFailure(step: .listProfiles, reason: .rejected(401))
        await fixture.gateway.setProfileConflict(availableAfterConflict: false)
        await fixture.gateway.setProfileRequeryError(failure)
        do { _ = try await run(fixture); XCTFail("Rejected lookup succeeded") }
        catch { XCTAssertEqual(error as? DeveloperServicesFailure, failure) }
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, ["profile:bundle:cert:device"])
    }

    func testProfileRequeryCancellationPropagatesWithoutAnotherCreation() async throws {
        let fixture = try setup(cached: true, missingProfile: true)
        await fixture.gateway.setProfileConflict(availableAfterConflict: false)
        await fixture.gateway.setProfileRequeryError(CancellationError())
        do { _ = try await run(fixture); XCTFail("Cancellation ignored") }
        catch { XCTAssertTrue(error is CancellationError) }
        let reads = await fixture.gateway.profileReads
        let mutations = await fixture.gateway.mutations
        let saved = try await fixture.store.loadPending()
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(mutations, ["profile:bundle:cert:device"])
        XCTAssertEqual(saved?.privateKeyPEM, try data("test-key", "pem"))
    }

    func testUnresolvedProfileConflictPreservesErrorAndKeyWithoutRepeatingCreation() async throws {
        let fixture = try setup(cached: true, missingProfile: true)
        await fixture.gateway.setProfileConflict(availableAfterConflict: false)
        do { _ = try await run(fixture); XCTFail("Conflict ignored") }
        catch { XCTAssertEqual(error as? DeveloperServicesFailure, .init(step: .createProfile, reason: .rejected(409))) }
        let mutations = await fixture.gateway.mutations
        let saved = try await fixture.store.loadPending()
        XCTAssertEqual(mutations, ["profile:bundle:cert:device"])
        XCTAssertEqual(saved?.privateKeyPEM, try data("test-key", "pem"))
        XCTAssertEqual(saved?.certificate?.id, "cert")
    }

    func testProfileConflictNeverAcceptsUnauthenticatedRequeryResult() async throws {
        let fixture = try setup(cached: true, missingProfile: true, wrongProfile: true)
        await fixture.gateway.setProfileConflict(availableAfterConflict: true)
        do { _ = try await run(fixture); XCTFail("Unauthenticated profile accepted") }
        catch { XCTAssertEqual(error as? DeveloperServicesFailure, .init(step: .createProfile, reason: .rejected(409))) }
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, ["profile:bundle:cert:device"])
    }

    func testProfileConflictRequeriesAndUsesAuthenticatedProfileWithoutSecondCreation() async throws {
        let fixture = try setup(cached: true, missingProfile: true)
        await fixture.gateway.setProfileConflict(availableAfterConflict: true, reason: .profileRejected(409, .existingProfile))
        let material = try await run(fixture)
        XCTAssertEqual(material.profileData, try data("profile-valid", "mobileprovision"))
        let mutations = await fixture.gateway.mutations
        let reads = await fixture.gateway.profileReads
        XCTAssertEqual(mutations, ["profile:bundle:cert:device"])
        XCTAssertEqual(reads, 2)
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testMissingIssuanceContentRecoversMatchingCertificateWithoutResubmittingCSR() async throws {
        let fixture = try setup(cached: false)
        await fixture.gateway.setMissingIssuanceContent()
        let material = try await run(fixture)
        XCTAssertEqual(material.profileData, try data("profile-valid", "mobileprovision"))
        let saved = try await fixture.store.loadPending()
        XCTAssertEqual(saved?.certificate?.id, "cert")
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, ["certificate"])
    }

    func testOldPendingKeyRecoversFromCertificateDetailsBeforeAnyCSR() async throws {
        let fixture = try setup(cached: true)
        let loaded = try await fixture.store.loadPending()
        var pending = try XCTUnwrap(loaded)
        pending.certificate = nil
        try await fixture.store.savePending(pending)
        await fixture.gateway.setMetadataOnlyCertificates()
        _ = try await run(fixture)
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, [])
        let detailReads = await fixture.gateway.detailReads
        XCTAssertEqual(detailReads, ["cert"])
        let saved = try await fixture.store.loadPending()
        XCTAssertEqual(saved?.certificate?.der, try data("profile-dev", "cer"))
    }

    func testUnavailableIssuancePersistsRecoveryStateAndDoesNotSubmitAgainOnRetry() async throws {
        let fixture = try setup(cached: false)
        await fixture.gateway.setMissingIssuanceContent()
        await fixture.gateway.setMetadataOnlyCertificates()
        await fixture.gateway.setDetailUnavailable()
        for _ in 0..<2 {
            do { _ = try await run(fixture); XCTFail("Missing certificate accepted") }
            catch { XCTAssertEqual(error as? DeveloperServicesError, .certificateRecoveryPending) }
        }
        let saved = try await fixture.store.loadPending()
        XCTAssertEqual(saved?.awaitingCertificate, true)
        XCTAssertNil(saved?.certificate)
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, ["certificate"])
        await fixture.gateway.setDetailUnavailable(false)
        _ = try await run(fixture)
        let recovered = try await fixture.store.loadPending()
        XCTAssertEqual(recovered?.certificate?.id, "cert")
        XCTAssertNotEqual(recovered?.awaitingCertificate, true)
        let finalMutations = await fixture.gateway.mutations
        XCTAssertEqual(finalMutations, ["certificate"])
    }

    func testRecoveryRejectsWrongPrivateKeyAndChangedDetailIdentity() async throws {
        for changedIdentity in [false, true] {
            let fixture = try setup(cached: true)
            let loaded = try await fixture.store.loadPending()
            let old = try XCTUnwrap(loaded)
            var pending = PendingSigningMaterial(privateKeyPEM: changedIdentity ? old.privateKeyPEM : try data("profile-other-key", "pem"), csr: old.csr, certificate: nil)
            pending.awaitingCertificate = true
            try await fixture.store.savePending(pending)
            await fixture.gateway.setMetadataOnlyCertificates()
            if changedIdentity { await fixture.gateway.setDetailIdentityChanged() }
            do { _ = try await run(fixture); XCTFail("Invalid recovery accepted") }
            catch { XCTAssertEqual(error as? DeveloperServicesError, changedIdentity ? .remoteChanged : .certificateRecoveryPending) }
            let mutations = await fixture.gateway.mutations
            XCTAssertEqual(mutations, [])
        }
    }

    func testRecoveryCancellationPreservesPendingKeyWithoutIssuingOrRevoking() async throws {
        let fixture = try setup(cached: true)
        let loaded = try await fixture.store.loadPending()
        var pending = try XCTUnwrap(loaded)
        pending.certificate = nil
        pending.awaitingCertificate = true
        try await fixture.store.savePending(pending)
        await fixture.gateway.setMetadataOnlyCertificates()
        await fixture.gateway.setDetailCancellation()
        do { _ = try await run(fixture); XCTFail("Cancellation ignored") }
        catch { XCTAssertTrue(error is CancellationError) }
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, [])
        let saved = try await fixture.store.loadPending()
        XCTAssertEqual(saved?.privateKeyPEM, pending.privateKeyPEM)
        XCTAssertEqual(saved?.awaitingCertificate, true)
    }

    func testRecoveryStateSurvivesSerializationAndOlderRecordsStillDecode() throws {
        let legacy = Data(#"{"privateKeyPEM":"AQ==","csr":"synthetic-csr"}"#.utf8)
        var pending = try JSONDecoder().decode(PendingSigningMaterial.self, from: legacy)
        XCTAssertNil(pending.awaitingCertificate)
        pending.awaitingCertificate = true
        let restored = try JSONDecoder().decode(PendingSigningMaterial.self, from: JSONEncoder().encode(pending))
        XCTAssertEqual(restored.awaitingCertificate, true)
        XCTAssertEqual(restored.privateKeyPEM, Data([1]))
    }

    func testCancellationDuringIssuanceKeepsDurableRecoveryStateBeforeRetry() async throws {
        let fixture = try setup(cached: false)
        await fixture.gateway.setMissingIssuanceContent()
        await fixture.gateway.setMetadataOnlyCertificates()
        await fixture.gateway.setDetailUnavailable()
        await fixture.gateway.setCancelOnIssuance(true)
        let date = now
        let provisioner = DeveloperServicesProvisioner(gateway: fixture.gateway, store: fixture.store,
            keys: fixture.keys, anchors: fixture.anchors, now: { date })
        let task = Task {
            try await provisioner.provision(app: .init(bundleID: "com.test.app", name: "Test"),
                deviceUDID: "SYNTHETIC-UDID", teamID: "TEAM12345", confirmRevocation: { _ in false })
        }
        do { _ = try await task.value; XCTFail("Cancellation ignored") }
        catch { XCTAssertTrue(error is CancellationError) }
        let saved = try await fixture.store.loadPending()
        XCTAssertEqual(saved?.awaitingCertificate, true)
        XCTAssertEqual(saved?.privateKeyPEM, try data("test-key", "pem"))
        await fixture.gateway.setCancelOnIssuance(false)
        do { _ = try await run(fixture); XCTFail("Missing certificate accepted") }
        catch { XCTAssertEqual(error as? DeveloperServicesError, .certificateRecoveryPending) }
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, ["certificate"])
    }

    func testUncertainNetworkOrServerFailureNeverResubmitsCSR() async throws {
        for failure in [DeveloperServicesError.network, .rejected(503), .rejected(408)] {
            let fixture = try setup(cached: false)
            await fixture.gateway.setIssuanceFailure(failure)
            do { _ = try await run(fixture); XCTFail("Issuance failure ignored") }
            catch { XCTAssertEqual(error as? DeveloperServicesError, failure) }
            let saved = try await fixture.store.loadPending()
            XCTAssertEqual(saved?.awaitingCertificate, true)
            do { _ = try await run(fixture); XCTFail("Uncertain issuance retried") }
            catch { XCTAssertEqual(error as? DeveloperServicesError, .certificateRecoveryPending) }
            let mutations = await fixture.gateway.mutations
            XCTAssertEqual(mutations, ["certificate"])
        }
    }

    func testDefiniteIssuanceRejectionAllowsLaterUserRetry() async throws {
        for failure in [DeveloperServicesError.rejected(400), .rejected(401), .rejected(429), .appleRejected(1234)] {
            let fixture = try setup(cached: false)
            await fixture.gateway.setIssuanceFailure(failure)
            do { _ = try await run(fixture); XCTFail("Rejection ignored") }
            catch { XCTAssertEqual(error as? DeveloperServicesError, failure) }
            let saved = try await fixture.store.loadPending()
            XCTAssertNotEqual(saved?.awaitingCertificate, true)
            await fixture.gateway.setIssuanceFailure(nil)
            _ = try await run(fixture)
            let mutations = await fixture.gateway.mutations
            XCTAssertEqual(mutations, ["certificate", "certificate"])
        }
    }

    func testUnauthorizedIssuanceCanResumeAfterRejectedStateWriteWasLocked() async throws {
        let fixture = try setup(cached: false)
        await fixture.gateway.setIssuanceFailure(.rejected(401), step: .createCertificate)
        await fixture.store.setFailClearingAttempt(true)
        do { _ = try await run(fixture); XCTFail("Rejected issuance succeeded") }
        catch { XCTAssertEqual(error as? DeveloperServicesFailure, .init(step: .createCertificate, reason: .rejected(401))) }
        let saved = try await fixture.store.loadPending()
        XCTAssertEqual(saved?.awaitingCertificate, true)
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, ["certificate"])
        await fixture.store.setFailClearingAttempt(false)
        await fixture.gateway.setIssuanceFailure(nil)
        _ = try await run(fixture)
        let retried = await fixture.gateway.mutations
        XCTAssertEqual(retried, ["certificate", "certificate"])
    }

    func testPostIssuanceLookupRejectionKeepsRecoveryState() async throws {
        let fixture = try setup(cached: false)
        await fixture.gateway.setIssuanceFailure(.rejected(401), step: .listCertificates)
        do { _ = try await run(fixture); XCTFail("Lookup rejection ignored") }
        catch {
            XCTAssertEqual(error as? DeveloperServicesFailure,
                .init(step: .listCertificates, reason: .rejected(401)))
        }
        let saved = try await fixture.store.loadPending()
        XCTAssertEqual(saved?.awaitingCertificate, true)
        do { _ = try await run(fixture); XCTFail("Certificate request retried after lookup failure") }
        catch { XCTAssertEqual(error as? DeveloperServicesError, .certificateRecoveryPending) }
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, ["certificate"])
    }

    func testFailedRecoveryMarkerWriteNeverSendsCSR() async throws {
        let fixture = try setup(cached: false)
        await fixture.store.setFailAwaitingWrite()
        do { _ = try await run(fixture); XCTFail("Recovery marker write failure ignored") }
        catch { XCTAssertEqual((error as? URLError)?.code, .cannotWriteToFile) }
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, [])
    }

    func testRecoveryRejectsMultipleMatchingCertificatesWithoutIssuance() async throws {
        let fixture = try setup(cached: true)
        let loaded = try await fixture.store.loadPending()
        var pending = try XCTUnwrap(loaded)
        pending.certificate = nil
        try await fixture.store.savePending(pending)
        await fixture.gateway.setDuplicateMatchingCertificate()
        do { _ = try await run(fixture); XCTFail("Ambiguous certificate accepted") }
        catch { XCTAssertEqual(error as? DeveloperServicesError, .issuedCertificateConflict) }
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, [])
    }

    func testRecoversIssuedCertificateAfterLostResponseUsingDurablePendingKey() async throws {
        let fixture = try setup(cached: true)
        let loaded = try await fixture.store.loadPending()
        var pending = try XCTUnwrap(loaded)
        pending.certificate = nil
        try await fixture.store.savePending(pending)
        _ = try await run(fixture)
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, [])
        let recovered = try await fixture.store.loadPending()
        XCTAssertEqual(recovered?.certificate?.id, "cert")
    }

    func testReusesDeviceExactBundleCertificateAndAuthenticatedProfileWithoutMutation() async throws {
        let fixture = try setup(cached: true)
        let result = try await run(fixture)
        XCTAssertEqual(result.profileData, try data("profile-valid", "mobileprovision"))
        XCTAssertEqual(Data(result.privateKeyPEM.utf8), try data("test-key", "pem"))
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, [])
    }

    func testRegistersOnlyExactDeviceAndBundleAndSavesKeyBeforeCSR() async throws {
        let fixture = try setup(cached: false, missingDevice: true, missingBundle: true, missingProfile: true)
        _ = try await run(fixture)
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, ["device:SYNTHETIC-UDID", "bundle:com.test.app", "certificate", "profile:bundle:cert:device"])
        let pending = await fixture.store.pending
        XCTAssertEqual(pending?.certificate?.id, "cert")
        XCTAssertEqual(pending?.privateKeyPEM, try data("test-key", "pem"))
    }

    func testMissingOrExpiredLocalCertificateIsNotReusedAndProfileFailureRetainsIssuedKey() async throws {
        let fixture = try setup(cached: false, missingProfile: true, failProfile: true)
        do { _ = try await run(fixture); XCTFail("Profile failure ignored") }
        catch { XCTAssertEqual(error as? DeveloperServicesError, .rejected(503)) }
        let pending = await fixture.store.pending
        XCTAssertEqual(pending?.certificate?.id, "cert")
        XCTAssertEqual(pending?.privateKeyPEM, try data("test-key", "pem"))
        let mutations = await fixture.gateway.mutations
        XCTAssertTrue(mutations.contains("certificate"))
    }

    func testFailedPendingKeyWriteNeverSendsCSR() async throws {
        let fixture = try setup(cached: false)
        await fixture.store.setFailWrites()
        do { _ = try await run(fixture); XCTFail("Keychain failure ignored") }
        catch {}
        let mutations = await fixture.gateway.mutations
        XCTAssertFalse(mutations.contains("certificate"))
    }

    func testExpiredRemoteCertificateRequiresNewCertificateAndMismatchedKeyCannotReuse() async throws {
        for mismatch in [false, true] {
            let fixture = try setup(cached: true, missingProfile: true)
            if mismatch {
                let loaded = try await fixture.store.loadPending()
                var pending = try XCTUnwrap(loaded)
                pending = PendingSigningMaterial(privateKeyPEM: try data("profile-other-key", "pem"), csr: "synthetic-csr", certificate: pending.certificate)
                try await fixture.store.savePending(pending)
            } else { await fixture.gateway.expireCertificate() }
            _ = try await run(fixture)
            let mutations = await fixture.gateway.mutations
            XCTAssertTrue(mutations.contains("certificate"))
        }
    }

    func testQuotaRevocationIncludesExpiredCertificatesAndDecliningNeverDeletes() async throws {
        let fixture = try setup(cached: false, quota: true)
        let recorder = RevocationRecorder()
        do {
            _ = try await run(fixture) { await recorder.record($0); return false }
            XCTFail("Revocation decline ignored")
        } catch { XCTAssertEqual(error as? ProvisioningError, .revocationDeclined) }
        let candidates = await recorder.list
        XCTAssertEqual(candidates.map(\.id), ["cert", "expired"])
        let mutations = await fixture.gateway.mutations
        XCTAssertFalse(mutations.contains { $0.hasPrefix("revoke:") })
        let pending = try await fixture.store.loadPending()
        XCTAssertNotEqual(pending?.awaitingCertificate, true)
    }

    func testRemoteCertificateChangeRequiresNewConfirmationWithoutDeletion() async throws {
        let fixture = try setup(cached: false, quota: true)
        do {
            _ = try await run(fixture) { _ in await fixture.gateway.changeCertificates(); return true }
            XCTFail("Changed remote state accepted")
        } catch { XCTAssertEqual(error as? DeveloperServicesError, .remoteChanged) }
        let mutations = await fixture.gateway.mutations
        XCTAssertFalse(mutations.contains { $0.hasPrefix("revoke:") })
    }

    func testConfirmedExactRevocationsInvalidateEachLocalCertificateThenRetry() async throws {
        let fixture = try setup(cached: false, missingProfile: true, quota: true)
        _ = try await run(fixture) { _ in true }
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations.filter { $0.hasPrefix("revoke:") }, ["revoke:cert", "revoke:expired"])
        let invalidated = await fixture.store.invalidated
        XCTAssertEqual(invalidated, ["cert", "expired"])
    }

    func testProfileMismatchIsNeverReturnedAndUnsupportedCapabilityStopsBeforeMutation() async throws {
        let wrong = try setup(cached: true, failProfile: true, wrongProfile: true)
        do { _ = try await run(wrong); XCTFail("Wrong profile accepted") } catch {}
        let unsupported = try setup(cached: true, capabilities: ["PUSH_NOTIFICATIONS"])
        do { _ = try await run(unsupported); XCTFail("Unsupported capability accepted") } catch {}
        let mutations = await unsupported.gateway.mutations
        XCTAssertEqual(mutations, [])
    }

    func testExistingAppGroupsCanReuseAuthenticatedProfileWithoutChangingRemoteConfiguration() async throws {
        let fixture = try setup(cached: true, capabilities: ["APP_GROUPS", "IN_APP_PURCHASE"],
                                profileName: "profile-optional-authorizations")
        let material = try await run(fixture)
        XCTAssertEqual(material.profileData, try data("profile-optional-authorizations", "mobileprovision"))
        let claims = try XCTUnwrap(PlistCodec.decode(ProfileParser.parse(material.profileData).signingEntitlements(
            for: "com.test.app", automaticProvisioning: true)) as? [String: Any])
        XCTAssertNil(claims["com.apple.security.application-groups"])
        XCTAssertNil(claims["com.apple.developer.kernel.increased-memory-limit"])
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, [])
    }

    func testAppGroupsDoesNotAllowAnUnknownCapabilityBeforeMutation() async throws {
        let fixture = try setup(cached: true, missingDevice: true, capabilities: ["APP_GROUPS", "LEGACY:FUTURE_FEATURE"])
        do { _ = try await run(fixture); XCTFail("Unknown capability accepted") }
        catch ProvisioningError.unsupportedIPA(_) {}
        let mutations = await fixture.gateway.mutations
        XCTAssertEqual(mutations, [])
    }

    private struct Fixture: Sendable {
        let gateway: ProvisioningGatewayFixture
        let store: PendingStoreFixture
        let keys: KeyFixture
        let anchors: [Data]
    }
    private func setup(cached: Bool, missingDevice: Bool = false, missingBundle: Bool = false, missingProfile: Bool = false,
                       failProfile: Bool = false, quota: Bool = false, wrongProfile: Bool = false,
                       capabilities: [String] = [], profileName: String = "profile-valid") throws -> Fixture {
        let cert = DeveloperCertificate(id: "cert", serial: "69", name: "Synthetic", expiry: now.addingTimeInterval(86400), der: try data("profile-dev", "cer"))
        let pending = PendingSigningMaterial(privateKeyPEM: try data("test-key", "pem"), csr: "synthetic-csr", certificate: cached ? cert : nil)
        let store = PendingStoreFixture(pending: cached ? pending : nil)
        let profile = DeveloperProfile(id: "profile", content: try data(wrongProfile ? "profile-unsigned" : profileName, wrongProfile ? "plist" : "mobileprovision"))
        let gateway = ProvisioningGatewayFixture(store: store, cert: cert, profile: profile, now: now, missingDevice: missingDevice, missingBundle: missingBundle, missingProfile: missingProfile, failProfile: failProfile, quota: quota, capabilities: capabilities)
        return Fixture(gateway: gateway, store: store, keys: KeyFixture(pending: pending), anchors: [try data("profile-root", "cer")])
    }
    private func run(_ fixture: Fixture, minimumProfileExpiry: Date? = nil,
                     confirmation: @escaping @Sendable ([CertificateRevocation]) async -> Bool = { _ in false }) async throws -> ProvisioningMaterial {
        let date = now
        return try await DeveloperServicesProvisioner(gateway: fixture.gateway, store: fixture.store, keys: fixture.keys, anchors: fixture.anchors, now: { date })
            .provision(app: .init(bundleID: "com.test.app", name: "Test"), deviceUDID: "SYNTHETIC-UDID", teamID: "TEAM12345",
                       minimumProfileExpiry: minimumProfileExpiry, confirmRevocation: confirmation)
    }
    private func data(_ name: String, _ ext: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: ext)))
    }
}

private struct KeyFixture: ProvisioningKeyGenerating { let pending: PendingSigningMaterial; func generate() throws -> PendingSigningMaterial { pending } }
private actor RevocationRecorder { var list: [CertificateRevocation] = []; func record(_ list: [CertificateRevocation]) { self.list = list } }
private actor PendingStoreFixture: ProvisioningMaterialStoring {
    var pending: PendingSigningMaterial?
    var invalidated: [String] = []
    private var failWrites = false
    private var failAwaitingWrite = false
    private var failClearingAttempt = false
    init(pending: PendingSigningMaterial?) { self.pending = pending }
    func setFailWrites() { failWrites = true }
    func setFailAwaitingWrite() { failAwaitingWrite = true }
    func setFailClearingAttempt(_ value: Bool) { failClearingAttempt = value }
    func loadPending() async throws -> PendingSigningMaterial? { pending }
    func savePending(_ material: PendingSigningMaterial) async throws {
        try Task.checkCancellation()
        if failClearingAttempt && material.awaitingCertificate == false { throw URLError(.cannotWriteToFile) }
        if failWrites || (failAwaitingWrite && material.awaitingCertificate == true) { throw URLError(.cannotWriteToFile) }
        pending = material
    }
    func invalidateCertificate(id: String) async throws { invalidated.append(id) }
}
private actor ProvisioningGatewayFixture: DeveloperServicesGateway {
    let store: PendingStoreFixture
    let cert: DeveloperCertificate
    let profile: DeveloperProfile
    var certs: [DeveloperCertificate]
    let missingDevice: Bool
    let missingBundle: Bool
    let missingProfile: Bool
    let failProfile: Bool
    var quota: Bool
    let capabilities: [String]
    var mutations: [String] = []
    private var missingIssuanceContent = false
    private var metadataOnly = false
    private var detailUnavailable = false
    private var detailIdentityChanged = false
    private var detailCancellation = false
    private var cancelOnIssuance = false
    private var issuanceFailure: DeveloperServicesError?
    private var issuanceFailureStep: DeveloperServicesStep?
    private var profileConflict: DeveloperServicesError?
    private var profileAvailableAfterConflict = false
    private var profileRequeryError: (any Error)?
    private(set) var profileReads = 0
    func setProfileRequeryError(_ error: any Error) { profileRequeryError = error }
    func setProfileConflict(availableAfterConflict: Bool, reason: DeveloperServicesError = .rejected(409)) {
        profileConflict = reason
        profileAvailableAfterConflict = availableAfterConflict
    }
    var detailReads: [String] = []
    func setMissingIssuanceContent() { missingIssuanceContent = true; certs = [] }
    func setMetadataOnlyCertificates() { metadataOnly = true }
    func setDetailUnavailable(_ value: Bool = true) { detailUnavailable = value }
    func setDetailIdentityChanged() { detailIdentityChanged = true }
    func setDetailCancellation() { detailCancellation = true }
    func setCancelOnIssuance(_ value: Bool) { cancelOnIssuance = value }
    func setIssuanceFailure(_ value: DeveloperServicesError?, step: DeveloperServicesStep? = nil) {
        issuanceFailure = value
        issuanceFailureStep = step
        if value != nil { certs = [] }
    }
    func setDuplicateMatchingCertificate() {
        certs.append(.init(id: "duplicate", serial: cert.serial, name: cert.name, expiry: cert.expiry, der: cert.der))
    }
    init(store: PendingStoreFixture, cert: DeveloperCertificate, profile: DeveloperProfile, now: Date, missingDevice: Bool, missingBundle: Bool, missingProfile: Bool, failProfile: Bool, quota: Bool, capabilities: [String]) {
        self.store = store; self.cert = cert; self.profile = profile; self.missingDevice = missingDevice; self.missingBundle = missingBundle
        self.missingProfile = missingProfile; self.failProfile = failProfile; self.quota = quota; self.capabilities = capabilities
        certs = [cert]
        if quota { certs.append(.init(id: "expired", serial: "02", name: "Expired", expiry: now.addingTimeInterval(-86400), der: nil)) }
    }
    func listDevices() async throws -> [DeveloperDevice] { missingDevice ? [] : [.init(id: "device", udid: "SYNTHETIC-UDID", enabled: true)] }
    func registerDevice(udid: String) async throws -> DeveloperDevice { mutations.append("device:" + udid); return .init(id: "device", udid: udid, enabled: true) }
    func findExactBundleID(_ identifier: String) async throws -> DeveloperBundle? { missingBundle ? nil : .init(id: "bundle", identifier: "com.test.app", capabilities: capabilities) }
    func createBundleID(_ identifier: String, name: String) async throws -> DeveloperBundle { mutations.append("bundle:" + identifier); return .init(id: "bundle", identifier: identifier, capabilities: []) }
    func listCertificates() async throws -> [DeveloperCertificate] {
        certs.map { .init(id: $0.id, serial: $0.serial, name: $0.name, expiry: $0.expiry, der: metadataOnly ? nil : $0.der) }
    }
    func certificateDetails(id: String) async throws -> DeveloperCertificate {
        detailReads.append(id)
        if detailCancellation { throw CancellationError() }
        return .init(id: detailIdentityChanged ? "wrong-cert" : cert.id, serial: cert.serial, name: cert.name, expiry: cert.expiry, der: detailUnavailable ? nil : cert.der)
    }
    func changeCertificates() { certs.append(.init(id: "new", serial: "03", name: "Changed", expiry: Date(), der: nil)) }
    func expireCertificate() { certs = [.init(id: cert.id, serial: cert.serial, name: cert.name, expiry: Date(timeIntervalSince1970: 0), der: cert.der)] }
    func createDevelopmentCertificate(csr: String) async throws -> DeveloperCertificate {
        guard let pending = await store.pending, pending.csr == csr, !pending.privateKeyPEM.isEmpty else { throw DeveloperServicesError.invalidResponse }
        mutations.append("certificate")
        if cancelOnIssuance { withUnsafeCurrentTask { $0?.cancel() } }
        if let issuanceFailure {
            if let issuanceFailureStep { throw DeveloperServicesFailure(step: issuanceFailureStep, reason: issuanceFailure) }
            throw issuanceFailure
        }
        if missingIssuanceContent {
            certs = [cert]
            throw DeveloperServicesFailure(step: .createCertificate, reason: .certificateResponse(.missingContent))
        }
        if quota && !certs.isEmpty { throw DeveloperServicesError.certificateQuota }
        return cert
    }
    func revokeCertificate(id: String) async throws { mutations.append("revoke:" + id); certs.removeAll { $0.id == id } }
    func listProfiles(bundleID: String) async throws -> [DeveloperProfile] {
        profileReads += 1
        if profileReads > 1, let error = profileRequeryError { throw error }
        if profileAvailableAfterConflict && mutations.contains("profile:bundle:cert:device") { return [profile] }
        return missingProfile ? [] : [profile]
    }
    func createDevelopmentProfile(bundleID: String, certificateID: String, deviceID: String) async throws -> DeveloperProfile {
        mutations.append("profile:\(bundleID):\(certificateID):\(deviceID)")
        if let profileConflict { throw DeveloperServicesFailure(step: .createProfile, reason: profileConflict) }
        if failProfile { throw DeveloperServicesError.rejected(503) }
        return profile
    }
}
