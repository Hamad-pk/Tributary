// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Base} from "./Base.t.sol";
import {Tributary, IERC20Min} from "../src/Tributary.sol";

/// Increment C2: auditor report (EIP-712), fallback opening, tier = max(baseline, report).
contract C2Test is Base {
    uint256 internal constant ORDER =
        0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;

    function _submit(uint256 id, uint8 tier) internal {
        Tributary.Report memory r = reportFor(id, tier);
        t.submitReport(id, r, sign(r));
    }

    function _tierOf(uint256 id) internal view returns (uint8) {
        return uint8(t.campaign(id).tier);
    }

    function _stateOf(uint256 id) internal view returns (Tributary.State) {
        return t.campaign(id).state;
    }

    // ------------------------------------------------------------------ TIER-2: max rule
    function test_TIER2_reportAboveBaselineRaisesTheTier() public {
        uint256 low = createWithBaseline(0);
        _submit(low, 2);
        assertEq(_tierOf(low), uint8(Tributary.Tier.High));

        uint256 low2 = createWithBaseline(0);
        _submit(low2, 1);
        assertEq(_tierOf(low2), uint8(Tributary.Tier.Medium));
    }

    function test_TIER2_reportEqualToBaselineKeepsTheTier() public {
        uint256 id = createWithBaseline(1);
        _submit(id, 1);
        assertEq(_tierOf(id), uint8(Tributary.Tier.Medium));
    }

    function test_TIER2_reportBelowBaselineIsAcceptedButIgnored() public {
        uint256 id = createWithBaseline(2); // High baseline
        _submit(id, 0); // auditor says Low
        Tributary.Campaign memory c = t.campaign(id);
        assertEq(uint8(c.tier), uint8(Tributary.Tier.High), "a report must never lower the tier");
        assertEq(uint8(c.state), uint8(Tributary.State.Open));
        assertTrue(c.reportAccepted);
    }

    function testFuzz_TIER2_finalTierIsExactlyTheMaxOfBaselineAndReport(
        uint8 baseChoice,
        uint8 reportTier
    ) public {
        baseChoice = uint8(bound(baseChoice, 0, 2));
        reportTier = uint8(bound(reportTier, 0, 2));
        uint256 id = createWithBaseline(baseChoice);
        _submit(id, reportTier);
        uint8 expected = reportTier > baseChoice ? reportTier : baseChoice;
        assertEq(_tierOf(id), expected);
        assertGe(_tierOf(id), baseChoice, "never below the baseline");
    }

    function testFuzz_TIER2_flagsAreInformationalAndNeverChangeTheTier(uint256 flags) public {
        uint256 a = createWithBaseline(1);
        uint256 b = createWithBaseline(1);
        Tributary.Report memory ra = reportFor(a, 1);
        ra.flags = flags;
        t.submitReport(a, ra, sign(ra));
        _submit(b, 1);
        assertEq(_tierOf(a), _tierOf(b));
        assertEq(t.campaign(a).flags, flags);
    }

    // ------------------------------------------------------------------ TIER-3: fallback to High
    function test_TIER3_openWithoutReportOpensAsHighEvenWhenTheBaselineIsLow() public {
        uint256 id = createWithBaseline(0);
        vm.warp(t.campaign(id).reportDeadline + 1);
        t.openWithoutReport(id);
        Tributary.Campaign memory c = t.campaign(id);
        assertEq(uint8(c.tier), uint8(Tributary.Tier.High));
        assertEq(
            uint8(c.baselineTier), uint8(Tributary.Tier.Low), "baseline is kept for the record"
        );
        assertFalse(c.reportAccepted);
        assertEq(uint8(c.state), uint8(Tributary.State.Open));
    }

    function test_TIER3_SAFE6_openWithoutReportOnlyAfterTheWindowAndExactlyAtTheBoundary() public {
        uint256 id = createWithBaseline(2);
        uint64 deadline = t.campaign(id).reportDeadline;

        vm.warp(deadline); // the last second of the window: only a report can open it
        vm.expectRevert(Tributary.ReportWindowOpen.selector);
        t.openWithoutReport(id);

        vm.warp(deadline + 1); // the first second after: only the fallback can open it
        t.openWithoutReport(id);
        assertEq(uint8(_stateOf(id)), uint8(Tributary.State.Open));
    }

    function test_TIER3_anyoneCanTriggerTheFallback() public {
        uint256 id = createWithBaseline(1);
        vm.warp(t.campaign(id).reportDeadline + 1);
        vm.prank(makeAddr("stranger"));
        t.openWithoutReport(id);
        assertEq(_tierOf(id), uint8(Tributary.Tier.High));
    }

    // ------------------------------------------------------------------ TIER-4: report binding
    function test_TIER4_reportForAnotherCampaignIdReverts() public {
        uint256 id1 = createWithBaseline(2);
        uint256 id2 = createWithBaseline(2);
        Tributary.Report memory r = reportFor(id2, 2);
        bytes memory sig = sign(r);
        vm.expectRevert(Tributary.ReportCampaignMismatch.selector);
        t.submitReport(id1, r, sig);
    }

    function test_TIER4_reportWithAnotherContentHashReverts() public {
        uint256 id = createWithBaseline(2);
        Tributary.Report memory r = reportFor(id, 2);
        r.contentHash = keccak256("different text");
        bytes memory sig = sign(r);
        vm.expectRevert(Tributary.ReportContentMismatch.selector);
        t.submitReport(id, r, sig);
    }

    function test_TIER4_reportWithAnotherPolicyVersionReverts() public {
        uint256 id = createWithBaseline(2);
        Tributary.Report memory r = reportFor(id, 2);
        r.policyVersion = 2;
        bytes memory sig = sign(r);
        vm.expectRevert(Tributary.ReportPolicyMismatch.selector);
        t.submitReport(id, r, sig);
    }

    function test_TIER4_tierValuesOutsideTheEnumRevert() public {
        uint256 id = createWithBaseline(2);
        Tributary.Report memory r = reportFor(id, 3);
        bytes memory sig = sign(r);
        vm.expectRevert(Tributary.InvalidTier.selector);
        t.submitReport(id, r, sig);

        r = reportFor(id, 255);
        sig = sign(r);
        vm.expectRevert(Tributary.InvalidTier.selector);
        t.submitReport(id, r, sig);
    }

    function test_TIER4_SAFE6_expiryBoundaryIsInclusive() public {
        uint256 id = createWithBaseline(2);
        Tributary.Report memory r = reportFor(id, 2);
        bytes memory sig = sign(r);

        vm.warp(r.expiry + 1);
        vm.expectRevert(Tributary.ReportExpired.selector);
        t.submitReport(id, r, sig);

        // exactly at expiry the report is still valid (use a fresh campaign inside the report window)
        uint256 id2 = createWithBaseline(2);
        Tributary.Report memory r2 = reportFor(id2, 2);
        r2.expiry = uint64(block.timestamp + 10);
        bytes memory sig2 = sign(r2);
        vm.warp(r2.expiry);
        t.submitReport(id2, r2, sig2);
        assertEq(uint8(_stateOf(id2)), uint8(Tributary.State.Open));
    }

    function test_TIER4_validityLongerThanOneDayOrNegativeRevert() public {
        uint256 id = createWithBaseline(2);
        Tributary.Report memory r = reportFor(id, 2);
        r.expiry = r.issuedAt + 1 days + 1;
        bytes memory sig = sign(r);
        vm.expectRevert(Tributary.ReportValidityTooLong.selector);
        t.submitReport(id, r, sig);

        r = reportFor(id, 2);
        r.expiry = r.issuedAt - 1;
        sig = sign(r);
        vm.expectRevert(Tributary.InvalidReportTimes.selector);
        t.submitReport(id, r, sig);

        r = reportFor(id, 2);
        r.expiry = r.issuedAt + 1 days; // exactly one day is the maximum allowed
        sig = sign(r);
        t.submitReport(id, r, sig);
        assertEq(uint8(_stateOf(id)), uint8(Tributary.State.Open));
    }

    function test_TIER4_THR2_aSignatureForOneCampaignCannotBeReplayedOnAnotherWithTheSameText()
        public
    {
        uint256 id1 = createWithBaseline(2);
        uint256 id2 = createWithBaseline(2); // same creator, same text, same content hash
        assertEq(t.campaign(id1).contentHash, t.campaign(id2).contentHash);

        Tributary.Report memory r1 = reportFor(id1, 2);
        bytes memory sig1 = sign(r1);

        Tributary.Report memory replay = _clone(r1);
        replay.campaignId = id2; // attacker rewrites the id so the plain checks pass
        vm.expectRevert(Tributary.InvalidSigner.selector);
        t.submitReport(id2, replay, sig1);
    }

    function test_TIER4_THR2_aSignatureForAnotherContractOrChainDomainIsRejected() public {
        uint256 id = createWithBaseline(2);
        Tributary.Report memory r = reportFor(id, 2);
        bytes memory otherContract = signWith(auditorPk, domainSepFor(address(0xBEEF)), r);
        vm.expectRevert(Tributary.InvalidSigner.selector);
        t.submitReport(id, r, otherContract);

        bytes32 otherChain = keccak256(
            abi.encode(
                DOMAIN_TYPEHASH,
                keccak256("Tributary"),
                keccak256("1"),
                block.chainid + 1,
                address(t)
            )
        );
        bytes memory wrongChain = signWith(auditorPk, otherChain, r);
        vm.expectRevert(Tributary.InvalidSigner.selector);
        t.submitReport(id, r, wrongChain);
    }

    function test_TIER4_THR1_tamperingWithAnySignedFieldAfterSigningBreaksTheSignature() public {
        uint256 id = createWithBaseline(0); // Low baseline: the attacker wants to flip High to Low
        Tributary.Report memory signed = reportFor(id, 2);
        bytes memory sig = sign(signed);

        Tributary.Report memory lowered = _clone(signed);
        lowered.tier = 0;
        vm.expectRevert(Tributary.InvalidSigner.selector);
        t.submitReport(id, lowered, sig);

        Tributary.Report memory otherFlags = _clone(signed);
        otherFlags.flags = 1;
        vm.expectRevert(Tributary.InvalidSigner.selector);
        t.submitReport(id, otherFlags, sig);

        Tributary.Report memory otherIssued = _clone(signed);
        otherIssued.issuedAt = signed.issuedAt + 1;
        vm.expectRevert(Tributary.InvalidSigner.selector);
        t.submitReport(id, otherIssued, sig);

        Tributary.Report memory otherExpiry = _clone(signed);
        otherExpiry.expiry = signed.expiry + 1;
        vm.expectRevert(Tributary.InvalidSigner.selector);
        t.submitReport(id, otherExpiry, sig);

        t.submitReport(id, signed, sig); // the untouched report still works
        assertEq(_tierOf(id), uint8(Tributary.Tier.High));
    }

    // ------------------------------------------------------------------ AUTH-1: only the auditor key
    function test_AUTH1_THR1_aForgedSignerIsRejected() public {
        uint256 id = createWithBaseline(2);
        (, uint256 attackerPk) = makeAddrAndKey("attacker");
        Tributary.Report memory r = reportFor(id, 2);
        bytes memory forged = signWith(attackerPk, domainSepFor(address(t)), r);
        vm.expectRevert(Tributary.InvalidSigner.selector);
        t.submitReport(id, r, forged);
        assertEq(uint8(_stateOf(id)), uint8(Tributary.State.PendingReport));
    }

    function test_AUTH1_creatorCannotSignItsOwnReport() public {
        (address creatorAddr, uint256 creatorPk) = makeAddrAndKey("creatorKey");
        assertTrue(creatorAddr != auditor);
        uint256 id = createWithBaseline(2);
        Tributary.Report memory r = reportFor(id, 0);
        bytes memory sig = signWith(creatorPk, domainSepFor(address(t)), r);
        vm.prank(creator);
        vm.expectRevert(Tributary.InvalidSigner.selector);
        t.submitReport(id, r, sig);
    }

    function test_AUTH1_zeroAuditorIsRejectedAtDeployment() public {
        vm.expectRevert(Tributary.ZeroAuditor.selector);
        new Tributary(IERC20Min(address(token)), address(0), productionParams());
        assertEq(t.auditor(), auditor);
    }

    function test_AUTH1_malformedSignaturesAreRejected() public {
        uint256 id = createWithBaseline(2);
        Tributary.Report memory r = reportFor(id, 2);
        bytes memory good = sign(r);

        vm.expectRevert(Tributary.BadSignature.selector);
        t.submitReport(id, r, "");
        vm.expectRevert(Tributary.BadSignature.selector);
        t.submitReport(id, r, abi.encodePacked(bytes32(0), bytes32(0))); // 64 bytes
        vm.expectRevert(Tributary.BadSignature.selector);
        t.submitReport(id, r, abi.encodePacked(good, uint8(0))); // 66 bytes

        // v outside {27, 28}
        for (uint8 v = 0; v < 3; v++) {
            bytes memory bad = abi.encodePacked(
                bytes32(good.length > 0 ? _slice(good, 0) : bytes32(0)), _slice(good, 32), v
            );
            vm.expectRevert(Tributary.BadSignature.selector);
            t.submitReport(id, r, bad);
        }
        vm.expectRevert(Tributary.BadSignature.selector);
        t.submitReport(id, r, abi.encodePacked(_slice(good, 0), _slice(good, 32), uint8(29)));
    }

    function test_AUTH1_signatureThatRecoversTheZeroAddressIsRejected() public {
        uint256 id = createWithBaseline(2);
        Tributary.Report memory r = reportFor(id, 2);
        // r = 0 and s = 0 make ecrecover return address(0); that must never count as a valid signer
        vm.expectRevert(Tributary.BadSignature.selector);
        t.submitReport(id, r, abi.encodePacked(bytes32(0), bytes32(0), uint8(27)));
    }

    function test_AUTH1_highSMalleableSignatureIsRejected() public {
        uint256 id = createWithBaseline(2);
        Tributary.Report memory r = reportFor(id, 2);
        bytes memory good = sign(r);
        bytes32 rr = _slice(good, 0);
        bytes32 ss = _slice(good, 32);
        uint8 v = uint8(good[64]);
        // the mirror signature (n - s, flipped v) is also valid ECDSA for the same digest; reject it
        bytes memory mirror =
            abi.encodePacked(rr, bytes32(ORDER - uint256(ss)), v == 27 ? uint8(28) : uint8(27));
        vm.expectRevert(Tributary.BadSignature.selector);
        t.submitReport(id, r, mirror);
        t.submitReport(id, r, good);
    }

    function test_AUTH1_anyoneCanRelayAValidReport() public {
        uint256 id = createWithBaseline(2);
        Tributary.Report memory r = reportFor(id, 1);
        bytes memory sig = sign(r);
        vm.prank(makeAddr("relayer"));
        t.submitReport(id, r, sig);
        assertEq(uint8(_stateOf(id)), uint8(Tributary.State.Open));
    }

    // ------------------------------------------------------------------ SAFE-7 / SAFE-2 / SAFE-6
    function test_SAFE7_aSecondReportIsRejected() public {
        uint256 id = createWithBaseline(0);
        _submit(id, 1);
        Tributary.Report memory r = reportFor(id, 2);
        bytes memory sig = sign(r);
        vm.expectRevert(Tributary.WrongState.selector);
        t.submitReport(id, r, sig);
    }

    function test_SAFE7_aReportAfterTheFallbackIsRejected() public {
        uint256 id = createWithBaseline(0);
        vm.warp(t.campaign(id).reportDeadline + 1);
        t.openWithoutReport(id);
        Tributary.Report memory r = reportFor(id, 0);
        bytes memory sig = sign(r);
        vm.expectRevert(Tributary.WrongState.selector);
        t.submitReport(id, r, sig);
    }

    function test_SAFE7_unknownCampaignsRevert() public {
        Tributary.Report memory r = Tributary.Report(99, bytes32(uint256(1)), 2, 0, 1, 1, 2);
        vm.expectRevert(Tributary.UnknownCampaign.selector);
        t.submitReport(99, r, new bytes(65));
        vm.expectRevert(Tributary.UnknownCampaign.selector);
        t.openWithoutReport(99);
        vm.expectRevert(Tributary.UnknownCampaign.selector);
        t.openWithoutReport(0);
    }

    function test_SAFE7_SAFE6_reportWindowBoundaryIsInclusive() public {
        uint256 id = createWithBaseline(2);
        uint64 deadline = t.campaign(id).reportDeadline;
        Tributary.Report memory r = reportFor(id, 2);
        r.expiry = r.issuedAt + 1 days; // long enough to outlive the window
        bytes memory sig = sign(r);

        vm.warp(deadline + 1);
        vm.expectRevert(Tributary.ReportWindowClosed.selector);
        t.submitReport(id, r, sig);

        vm.warp(deadline);
        t.submitReport(id, r, sig);
        assertEq(uint8(_stateOf(id)), uint8(Tributary.State.Open));
    }

    function test_SAFE2_tierIsFixedOnceOpen() public {
        uint256 id = createWithBaseline(1);
        _submit(id, 1);
        Tributary.Report memory higher = reportFor(id, 2);
        bytes memory sig = sign(higher);
        vm.expectRevert(Tributary.WrongState.selector);
        t.submitReport(id, higher, sig);
        vm.warp(t.campaign(id).reportDeadline + 1);
        vm.expectRevert(Tributary.WrongState.selector);
        t.openWithoutReport(id);
        assertEq(_tierOf(id), uint8(Tributary.Tier.Medium));
    }

    // ------------------------------------------------------------------ SAFE-1: opening
    function test_SAFE1_openingSetsStateTimesAndFundingDeadline() public {
        uint256 id = createWithBaseline(1);
        vm.warp(block.timestamp + 100);
        _submit(id, 1);
        Tributary.Campaign memory c = t.campaign(id);
        assertEq(uint8(c.state), uint8(Tributary.State.Open));
        assertEq(c.openedAt, block.timestamp);
        assertEq(c.deadline, block.timestamp + c.duration);
        assertEq(c.goal, 1_000 * ONE, "creation fields are untouched");

        uint256 id2 = createWithBaseline(1);
        vm.warp(t.campaign(id2).reportDeadline + 1);
        t.openWithoutReport(id2);
        Tributary.Campaign memory c2 = t.campaign(id2);
        assertEq(c2.openedAt, block.timestamp);
        assertEq(c2.deadline, block.timestamp + c2.duration);
    }

    function test_SAFE1_openingEmitsCampaignOpenedOnBothPaths() public {
        uint256 id = createWithBaseline(0);
        Tributary.Report memory r = reportFor(id, 1);
        r.flags = 5;
        bytes memory sig = sign(r);
        vm.expectEmit(true, false, false, true, address(t));
        emit Tributary.CampaignOpened(
            id,
            Tributary.Tier.Medium,
            Tributary.Tier.Low,
            true,
            1,
            5,
            uint64(block.timestamp + 7 days)
        );
        t.submitReport(id, r, sig);

        uint256 id2 = createWithBaseline(0);
        vm.warp(t.campaign(id2).reportDeadline + 1);
        vm.expectEmit(true, false, false, true, address(t));
        emit Tributary.CampaignOpened(
            id2,
            Tributary.Tier.High,
            Tributary.Tier.Low,
            false,
            0,
            0,
            uint64(block.timestamp + 7 days)
        );
        t.openWithoutReport(id2);
    }

    function test_SAFE1_provisionalTierBeforeOpeningIsTheBaseline() public {
        uint256 id = createWithBaseline(1);
        assertEq(_tierOf(id), uint8(Tributary.Tier.Medium));
        assertEq(uint8(_stateOf(id)), uint8(Tributary.State.PendingReport));
    }

    // ------------------------------------------------------------------ AUD-3: digest agrees with an independent implementation
    function test_AUD3_reportDigestMatchesTheIndependentPythonVector() public {
        string memory j = vm.readFile("docs/vectors/report-v1.json");
        address verifying = vm.parseJsonAddress(j, ".domain.verifyingContract");
        bytes32 ds = keccak256(
            abi.encode(
                DOMAIN_TYPEHASH,
                keccak256("Tributary"),
                keccak256("1"),
                vm.parseJsonUint(j, ".domain.chainId"),
                verifying
            )
        );
        assertEq(ds, vm.parseJsonBytes32(j, ".domainSeparator"), "domain separator");

        Tributary.Report memory r = Tributary.Report({
            campaignId: vm.parseJsonUint(j, ".report.campaignId"),
            contentHash: vm.parseJsonBytes32(j, ".report.contentHash"),
            tier: uint8(vm.parseJsonUint(j, ".report.tier")),
            flags: vm.parseJsonUint(j, ".report.flags"),
            policyVersion: vm.parseJsonUint(j, ".report.policyVersion"),
            issuedAt: uint64(vm.parseJsonUint(j, ".report.issuedAt")),
            expiry: uint64(vm.parseJsonUint(j, ".report.expiry"))
        });
        bytes32 digest = t.exposedDigest(ds, r);
        assertEq(
            digest,
            vm.parseJsonBytes32(j, ".digest"),
            "contract digest must equal the Python digest"
        );

        address signer = ecrecover(
            digest,
            uint8(vm.parseJsonUint(j, ".signature.v")),
            vm.parseJsonBytes32(j, ".signature.r"),
            vm.parseJsonBytes32(j, ".signature.s")
        );
        assertEq(
            signer,
            vm.parseJsonAddress(j, ".auditorAddress"),
            "Python signature must verify against the digest"
        );
    }

    function testFuzz_AUD3_contractDigestEqualsTheTestsOwnEncoding(
        uint256 id,
        bytes32 contentHash,
        uint8 tier,
        uint256 flags,
        uint256 policy,
        uint64 issuedAt,
        uint64 expiry
    ) public view {
        Tributary.Report memory r = Tributary.Report(
            id, contentHash, tier, flags, policy, issuedAt, expiry
        );
        assertEq(t.reportDigest(r), digestFor(domainSepFor(address(t)), r));
        assertEq(t.domainSeparator(), domainSepFor(address(t)));
    }

    /// Memory structs are references in Solidity: tampering tests need a real copy.
    function _clone(Tributary.Report memory r) private pure returns (Tributary.Report memory) {
        return Tributary.Report(
            r.campaignId, r.contentHash, r.tier, r.flags, r.policyVersion, r.issuedAt, r.expiry
        );
    }

    function _slice(bytes memory b, uint256 offset) private pure returns (bytes32 out) {
        for (uint256 i = 0; i < 32; i++) {
            out |= bytes32(b[offset + i]) >> (i * 8);
        }
    }
}
