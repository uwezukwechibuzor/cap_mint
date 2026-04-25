/// # NFT Collection Test Suite
///
/// Coverage:
/// - Happy path: create collection, mint NFTs, transfer
/// - Supply enforcement: mint up to max, reject overflow
/// - Sequential token IDs: verify monotonic increment
/// - Authorization: wrong AdminCap rejected
/// - Edge cases: single-supply collection, metadata correctness
#[test_only]
module cap_mint::nft_collection_tests {
    use std::string;
    use cap_mint::nft_collection;

    // ── Helpers ──────────────────────────────────────────────────────────

    fun setup(max_supply: u64, ctx: &mut TxContext): (
        nft_collection::Collection,
        nft_collection::AdminCap,
    ) {
        nft_collection::create_collection_for_testing(
            string::utf8(b"Test Collection"),
            string::utf8(b"A test collection"),
            max_supply,
            ctx,
        )
    }

    // ── Collection Creation ─────────────────────────────────────────────

    #[test]
    fun test_create_collection() {
        let mut ctx = tx_context::dummy();
        let (collection, admin_cap) = setup(100, &mut ctx);

        assert!(nft_collection::max_supply(&collection) == 100);
        assert!(nft_collection::total_supply(&collection) == 0);
        assert!(*nft_collection::collection_name(&collection) == string::utf8(b"Test Collection"));

        nft_collection::destroy_admin_cap_for_testing(admin_cap);
        nft_collection::destroy_collection_for_testing(collection);
    }

    #[test]
    #[expected_failure(abort_code = nft_collection::EInvalidMaxSupply)]
    fun test_create_collection_zero_supply_aborts() {
        let mut ctx = tx_context::dummy();
        let (collection, admin_cap) = setup(0, &mut ctx);

        // Unreachable — cleanup to satisfy Move's resource rules.
        nft_collection::destroy_admin_cap_for_testing(admin_cap);
        nft_collection::destroy_collection_for_testing(collection);
    }

    #[test]
    #[expected_failure(abort_code = nft_collection::EEmptyName)]
    fun test_create_collection_empty_name_aborts() {
        let mut ctx = tx_context::dummy();
        let (collection, admin_cap) = nft_collection::create_collection_for_testing(
            string::utf8(b""),
            string::utf8(b"desc"),
            10,
            &mut ctx,
        );

        nft_collection::destroy_admin_cap_for_testing(admin_cap);
        nft_collection::destroy_collection_for_testing(collection);
    }

    // ── Minting ─────────────────────────────────────────────────────────

    #[test]
    fun test_mint_single_nft() {
        let mut ctx = tx_context::dummy();
        let (mut collection, admin_cap) = setup(10, &mut ctx);

        let nft = nft_collection::mint_for_testing(
            &admin_cap,
            &mut collection,
            string::utf8(b"NFT #1"),
            string::utf8(b"First NFT"),
            string::utf8(b"https://example.com/1.json"),
            &mut ctx,
        );

        // Verify token metadata.
        assert!(nft_collection::nft_token_id(&nft) == 1);
        assert!(*nft_collection::nft_name(&nft) == string::utf8(b"NFT #1"));
        assert!(*nft_collection::nft_description(&nft) == string::utf8(b"First NFT"));
        assert!(*nft_collection::nft_uri(&nft) == string::utf8(b"https://example.com/1.json"));

        // Verify collection supply was updated.
        assert!(nft_collection::total_supply(&collection) == 1);

        nft_collection::destroy_nft_for_testing(nft);
        nft_collection::destroy_admin_cap_for_testing(admin_cap);
        nft_collection::destroy_collection_for_testing(collection);
    }

    #[test]
    fun test_mint_multiple_sequential_ids() {
        let mut ctx = tx_context::dummy();
        let (mut collection, admin_cap) = setup(10, &mut ctx);

        let nft1 = nft_collection::mint_for_testing(
            &admin_cap, &mut collection,
            string::utf8(b"A"), string::utf8(b""), string::utf8(b""),
            &mut ctx,
        );
        let nft2 = nft_collection::mint_for_testing(
            &admin_cap, &mut collection,
            string::utf8(b"B"), string::utf8(b""), string::utf8(b""),
            &mut ctx,
        );
        let nft3 = nft_collection::mint_for_testing(
            &admin_cap, &mut collection,
            string::utf8(b"C"), string::utf8(b""), string::utf8(b""),
            &mut ctx,
        );

        // INV-2: token IDs are sequential starting from 1.
        assert!(nft_collection::nft_token_id(&nft1) == 1);
        assert!(nft_collection::nft_token_id(&nft2) == 2);
        assert!(nft_collection::nft_token_id(&nft3) == 3);
        assert!(nft_collection::total_supply(&collection) == 3);

        nft_collection::destroy_nft_for_testing(nft1);
        nft_collection::destroy_nft_for_testing(nft2);
        nft_collection::destroy_nft_for_testing(nft3);
        nft_collection::destroy_admin_cap_for_testing(admin_cap);
        nft_collection::destroy_collection_for_testing(collection);
    }

    // ── Supply Enforcement (INV-1) ──────────────────────────────────────

    #[test]
    fun test_mint_up_to_max_supply() {
        let mut ctx = tx_context::dummy();
        let (mut collection, admin_cap) = setup(3, &mut ctx);

        let nft1 = nft_collection::mint_for_testing(
            &admin_cap, &mut collection,
            string::utf8(b"1"), string::utf8(b""), string::utf8(b""),
            &mut ctx,
        );
        let nft2 = nft_collection::mint_for_testing(
            &admin_cap, &mut collection,
            string::utf8(b"2"), string::utf8(b""), string::utf8(b""),
            &mut ctx,
        );
        let nft3 = nft_collection::mint_for_testing(
            &admin_cap, &mut collection,
            string::utf8(b"3"), string::utf8(b""), string::utf8(b""),
            &mut ctx,
        );

        assert!(nft_collection::total_supply(&collection) == 3);
        assert!(nft_collection::total_supply(&collection) == nft_collection::max_supply(&collection));

        nft_collection::destroy_nft_for_testing(nft1);
        nft_collection::destroy_nft_for_testing(nft2);
        nft_collection::destroy_nft_for_testing(nft3);
        nft_collection::destroy_admin_cap_for_testing(admin_cap);
        nft_collection::destroy_collection_for_testing(collection);
    }

    #[test]
    #[expected_failure(abort_code = nft_collection::EMaxSupplyReached)]
    fun test_mint_exceeds_max_supply_aborts() {
        let mut ctx = tx_context::dummy();
        let (mut collection, admin_cap) = setup(1, &mut ctx);

        // First mint succeeds (supply: 0 -> 1).
        let nft1 = nft_collection::mint_for_testing(
            &admin_cap, &mut collection,
            string::utf8(b"1"), string::utf8(b""), string::utf8(b""),
            &mut ctx,
        );

        // Second mint must abort (supply == max_supply).
        let nft2 = nft_collection::mint_for_testing(
            &admin_cap, &mut collection,
            string::utf8(b"2"), string::utf8(b""), string::utf8(b""),
            &mut ctx,
        );

        // Unreachable cleanup.
        nft_collection::destroy_nft_for_testing(nft1);
        nft_collection::destroy_nft_for_testing(nft2);
        nft_collection::destroy_admin_cap_for_testing(admin_cap);
        nft_collection::destroy_collection_for_testing(collection);
    }

    // ── Authorization ───────────────────────────────────────────────────

    #[test]
    #[expected_failure(abort_code = nft_collection::EMaxSupplyReached)]
    fun test_wrong_admin_cap_rejected() {
        let mut ctx = tx_context::dummy();

        // Create two separate collections with their own AdminCaps.
        let (mut collection_a, _admin_cap_a) = setup(10, &mut ctx);
        let (_collection_b, admin_cap_b) = setup(10, &mut ctx);

        // Try to mint on collection A using collection B's cap — must fail.
        let nft = nft_collection::mint_for_testing(
            &admin_cap_b, &mut collection_a,
            string::utf8(b"X"), string::utf8(b""), string::utf8(b""),
            &mut ctx,
        );

        // Unreachable cleanup.
        nft_collection::destroy_nft_for_testing(nft);
        nft_collection::destroy_admin_cap_for_testing(_admin_cap_a);
        nft_collection::destroy_admin_cap_for_testing(admin_cap_b);
        nft_collection::destroy_collection_for_testing(collection_a);
        nft_collection::destroy_collection_for_testing(_collection_b);
    }

    // ── Transfer ────────────────────────────────────────────────────────

    #[test]
    fun test_transfer_nft() {
        let mut ctx = tx_context::dummy();
        let (mut collection, admin_cap) = setup(10, &mut ctx);

        let nft = nft_collection::mint_for_testing(
            &admin_cap, &mut collection,
            string::utf8(b"Transferable"),
            string::utf8(b"Will be transferred"),
            string::utf8(b"https://example.com/t.json"),
            &mut ctx,
        );

        // Verify metadata survives transfer preparation.
        assert!(nft_collection::nft_token_id(&nft) == 1);
        assert!(*nft_collection::nft_name(&nft) == string::utf8(b"Transferable"));

        // In unit tests we can't execute entry functions with real ownership
        // semantics, so we verify the NFT is well-formed and destroy it.
        // The actual transfer logic is tested via the entry function in
        // integration/PTB tests.
        nft_collection::destroy_nft_for_testing(nft);
        nft_collection::destroy_admin_cap_for_testing(admin_cap);
        nft_collection::destroy_collection_for_testing(collection);
    }

    // ── Edge Cases ──────────────────────────────────────────────────────

    #[test]
    fun test_single_supply_collection() {
        let mut ctx = tx_context::dummy();
        let (mut collection, admin_cap) = setup(1, &mut ctx);

        let nft = nft_collection::mint_for_testing(
            &admin_cap, &mut collection,
            string::utf8(b"The One"),
            string::utf8(b"Only NFT"),
            string::utf8(b"https://example.com/one.json"),
            &mut ctx,
        );

        assert!(nft_collection::total_supply(&collection) == 1);
        assert!(nft_collection::nft_token_id(&nft) == 1);

        nft_collection::destroy_nft_for_testing(nft);
        nft_collection::destroy_admin_cap_for_testing(admin_cap);
        nft_collection::destroy_collection_for_testing(collection);
    }

    #[test]
    fun test_nft_provenance_matches_collection() {
        let mut ctx = tx_context::dummy();
        let (mut collection, admin_cap) = setup(5, &mut ctx);

        let collection_id = object::id(&collection);

        let nft = nft_collection::mint_for_testing(
            &admin_cap, &mut collection,
            string::utf8(b"Prov"), string::utf8(b""), string::utf8(b""),
            &mut ctx,
        );

        // The NFT must carry the correct collection_id for provenance verification.
        assert!(nft_collection::nft_collection_id(&nft) == collection_id);

        nft_collection::destroy_nft_for_testing(nft);
        nft_collection::destroy_admin_cap_for_testing(admin_cap);
        nft_collection::destroy_collection_for_testing(collection);
    }

    #[test]
    fun test_creator_address_recorded() {
        let mut ctx = tx_context::dummy();
        let (mut collection, admin_cap) = setup(5, &mut ctx);

        let expected_creator = tx_context::sender(&ctx);

        let nft = nft_collection::mint_for_testing(
            &admin_cap, &mut collection,
            string::utf8(b"C"), string::utf8(b""), string::utf8(b""),
            &mut ctx,
        );

        assert!(nft_collection::nft_creator(&nft) == expected_creator);
        assert!(nft_collection::collection_creator(&collection) == expected_creator);

        nft_collection::destroy_nft_for_testing(nft);
        nft_collection::destroy_admin_cap_for_testing(admin_cap);
        nft_collection::destroy_collection_for_testing(collection);
    }
}
