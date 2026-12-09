// SPDX-License-Identifier: LGPL-3.0-only
pragma solidity 0.8.28;

// Canonical addresses (same on 1, 8453, 84532, 4663, 46630). Sources: test/fixtures/*/manifest.json;
// Manifests.t.sol checks that every constant here equals its manifest entry.
library Canonical {
    address internal constant SINGLETON_FACTORY = 0x914d7Fec6aaC8cd542e72Bca78B30650d45643d7;

    // safe-smart-account v1.5.0
    address internal constant SAFE = 0xFf51A5898e281Db6DfC7855790607438dF2ca44b;
    address internal constant SAFE_L2 = 0xEdd160fEBBD92E350D4D398fb636302fccd67C7e;
    address internal constant SAFE_PROXY_FACTORY = 0x14F2982D601c9458F93bd70B218933A6f8165e7b;
    address internal constant COMPATIBILITY_FALLBACK_HANDLER = 0x3EfCBb83A4A7AfcB4F68D501E2c2203a38be77f4;
    address internal constant EXTENSIBLE_FALLBACK_HANDLER = 0x85a8ca358D388530ad0fB95D0cb89Dd44Fc242c3;
    address internal constant MULTI_SEND_CALL_ONLY = 0xA83c336B20401Af773B6219BA5027174338D1836;

    // account-abstraction v0.7.0, safe-modules 4337 v0.3.0
    address internal constant ENTRY_POINT_V07 = 0x0000000071727De22E5E9d8BAf0edAc6f37da032;
    address internal constant SAFE_4337_MODULE = 0x75cf11467937ce3F2f357CE24ffc3DBF8fD5c226;
    address internal constant SAFE_MODULE_SETUP = 0x2dd68b007B46fBe91B9A7c3EDa5A7a1063cB5b47;

    // safe-modules passkey v0.2.1 (gitleaks generic-api-key misreads these public addresses as keys)
    address internal constant WEBAUTHN_SIGNER_FACTORY = 0x1d31F259eE307358a26dFb23EB365939E8641195; // gitleaks:allow public address
    address internal constant WEBAUTHN_SIGNER_SINGLETON = 0x4E27b51350e6c2083EE19011120F50DAfEc5CA50; // gitleaks:allow public address
    address internal constant WEBAUTHN_SHARED_SIGNER = 0x94a4F6affBd8975951142c3999aEAB7ecee555c2; // gitleaks:allow public address
    address internal constant DAIMO_P256_VERIFIER = 0xc2b78104907F722DABAc4C69f826a522B2754De4;
    // RIP-7212 precompile; present on all five chains (plan section 4 probe), absent in a plain local EVM,
    // where the P256 library falls back to the Daimo verifier.
    address internal constant P256_PRECOMPILE = address(0x100);
}
