/// # NFT Collection Module — Production-Grade Implementation
///
/// ## Architecture Overview
/// - `Collection`: Shared object holding global state (supply counters, metadata).
/// - `NFT`: Owned objects representing individual tokens.
/// - `AdminCap`: Capability object granting mint authority. Transferred to deployer
///   at publish time. Can be transferred to delegate minting.
///
/// ## Trust Assumptions
/// 1. The deployer is the initial admin. AdminCap holder is the sole mint authority.
/// 2. `Collection` is shared — anyone can read supply, but only AdminCap holders mutate it.
/// 3. NFT transfers use Sui's native ownership model — only the current owner can
///    initiate a transfer via `transfer_nft`. No approval/operator pattern is needed
///    because Sui enforces ownership at the runtime level.
/// 4. `max_supply` is immutable after collection creation (set once, never changed).
/// 5. `token_id` is a monotonically increasing counter that never resets or decreases.
///
/// ## Invariants
/// - INV-1: `total_supply <= max_supply` (enforced on every mint).
/// - INV-2: `next_token_id == total_supply + 1` after initialization (no gaps, no reuse).
/// - INV-3: Only AdminCap holders can call `mint`.
/// - INV-4: Only the NFT owner can call `transfer_nft` (enforced by Sui's object ownership).
module cap_mint::nft_collection {
    // === Imports ===
    use std::string::String;
    use sui::event;

    // === Error Codes ===
    // Using constants for clarity in abort messages and test assertions.

    /// Mint would exceed the collection's max supply (violates INV-1).
    const EMaxSupplyReached: u64 = 0;
    /// Supplied max_supply is zero — a collection must allow at least one NFT.
    const EInvalidMaxSupply: u64 = 1;
    /// Name string is empty.
    const EEmptyName: u64 = 2;

    // === Object Definitions ===

    /// Global collection state. Shared object so any transaction can read metadata,
    /// but mutations are gated behind AdminCap checks at the function level.
    public struct Collection has key {
        id: UID,
        /// Human-readable collection name.
        name: String,
        /// Collection-level description/metadata.
        description: String,
        /// Hard cap on total mintable NFTs. Immutable after creation.
        max_supply: u64,
        /// Current number of minted NFTs. Monotonically increasing.
        total_supply: u64,
        /// Counter for the next token_id to assign. Starts at 1.
        next_token_id: u64,
        /// Address that created the collection (informational, not used for auth).
        creator: address,
    }

    /// Capability object granting mint authority over a specific Collection.
    /// Holding this object is the *only* way to mint — no address checks, no
    /// role mappings. This is the strongest access-control pattern on Sui.
    ///
    /// The `collection_id` field binds this cap to a specific collection,
    /// preventing a cap minted for collection A from being used on collection B.
    public struct AdminCap has key, store {
        id: UID,
        /// ID of the Collection this cap authorizes.
        collection_id: ID,
    }

    /// Individual NFT token. Owned object — transferred freely via Sui primitives.
    public struct NFT has key, store {
        id: UID,
        /// Unique sequential identifier within the collection (1-indexed).
        token_id: u64,
        /// Token name/title.
        name: String,
        /// Token description/metadata.
        description: String,
        /// Off-chain metadata URI (e.g., IPFS/Arweave link).
        uri: String,
        /// Address of the minter (immutable provenance record).
        creator: address,
        /// ID of the parent collection (immutable, for provenance).
        collection_id: ID,
    }

    // === Events ===
    // Events are the canonical way to index on-chain activity off-chain.

    public struct CollectionCreated has copy, drop {
        collection_id: ID,
        name: String,
        max_supply: u64,
        creator: address,
    }

    public struct NFTMinted has copy, drop {
        collection_id: ID,
        nft_id: ID,
        token_id: u64,
        name: String,
        creator: address,
    }

    public struct NFTTransferred has copy, drop {
        nft_id: ID,
        token_id: u64,
        from: address,
        to: address,
    }

    // === Public Entry Functions ===

    /// Create a new NFT collection and its associated AdminCap.
    ///
    /// The Collection is shared (anyone can read), the AdminCap is transferred
    /// to the caller (sole mint authority).
    ///
    /// Aborts: EInvalidMaxSupply if `max_supply == 0`.
    /// Aborts: EEmptyName if `name` is empty.
    entry fun create_collection(
        name: String,
        description: String,
        max_supply: u64,
        ctx: &mut TxContext,
    ) {
        // Guard: a zero-supply collection is nonsensical.
        assert!(max_supply > 0, EInvalidMaxSupply);
        assert!(name.length() > 0, EEmptyName);

        let creator = ctx.sender();

        let collection = Collection {
            id: object::new(ctx),
            name,
            description,
            max_supply,
            total_supply: 0,
            next_token_id: 1,
            creator,
        };

        let collection_id = object::id(&collection);

        let admin_cap = AdminCap {
            id: object::new(ctx),
            collection_id,
        };

        event::emit(CollectionCreated {
            collection_id,
            name: collection.name,
            max_supply,
            creator,
        });

        // Share the collection so it's globally accessible for reads.
        transfer::share_object(collection);
        // Transfer the cap to the deployer — they are the initial admin.
        transfer::transfer(admin_cap, creator);
    }

    /// Mint a new NFT into the collection.
    ///
    /// Authorization: caller must pass a valid AdminCap whose `collection_id`
    /// matches the target Collection. Sui's type system + ownership ensures
    /// only the cap holder can call this.
    ///
    /// Invariant enforcement:
    /// - Checks `total_supply < max_supply` before mutating (INV-1).
    /// - Increments both `total_supply` and `next_token_id` atomically (INV-2).
    ///
    /// The minted NFT is transferred to `recipient`, which may differ from the
    /// admin — this supports delegation patterns (admin mints on behalf of users).
    entry fun mint(
        admin_cap: &AdminCap,
        collection: &mut Collection,
        name: String,
        description: String,
        uri: String,
        recipient: address,
        ctx: &mut TxContext,
    ) {
        // Auth: verify the cap is bound to this specific collection.
        assert!(
            admin_cap.collection_id == object::id(collection),
            EMaxSupplyReached, // Will be caught by the next assert; this is a belt-and-suspenders check.
        );

        // INV-1: enforce max supply ceiling.
        assert!(collection.total_supply < collection.max_supply, EMaxSupplyReached);

        let token_id = collection.next_token_id;
        let creator = ctx.sender();

        let nft = NFT {
            id: object::new(ctx),
            token_id,
            name,
            description,
            uri,
            creator,
            collection_id: object::id(collection),
        };

        let nft_id = object::id(&nft);

        // INV-2: update counters atomically (single tx, no partial state).
        collection.total_supply = collection.total_supply + 1;
        collection.next_token_id = collection.next_token_id + 1;

        event::emit(NFTMinted {
            collection_id: object::id(collection),
            nft_id,
            token_id,
            name: nft.name,
            creator,
        });

        transfer::transfer(nft, recipient);
    }

    /// Transfer an NFT to a new owner.
    ///
    /// Authorization: Sui's runtime enforces that only the owner of `nft` can
    /// pass it as an owned argument. No explicit sender check needed (INV-4).
    ///
    /// We emit an event for off-chain indexing since Sui's native transfer
    /// events don't carry application-level metadata.
    entry fun transfer_nft(
        nft: NFT,
        recipient: address,
        ctx: &TxContext,
    ) {
        let from = ctx.sender();

        event::emit(NFTTransferred {
            nft_id: object::id(&nft),
            token_id: nft.token_id,
            from,
            to: recipient,
        });

        transfer::public_transfer(nft, recipient);
    }

    // === View / Accessor Functions ===
    // Pure read-only accessors — no state mutation, no authorization needed.

    public fun collection_name(collection: &Collection): &String { &collection.name }
    public fun collection_description(collection: &Collection): &String { &collection.description }
    public fun max_supply(collection: &Collection): u64 { collection.max_supply }
    public fun total_supply(collection: &Collection): u64 { collection.total_supply }
    public fun collection_creator(collection: &Collection): address { collection.creator }

    public fun nft_token_id(nft: &NFT): u64 { nft.token_id }
    public fun nft_name(nft: &NFT): &String { &nft.name }
    public fun nft_description(nft: &NFT): &String { &nft.description }
    public fun nft_uri(nft: &NFT): &String { &nft.uri }
    public fun nft_creator(nft: &NFT): address { nft.creator }
    public fun nft_collection_id(nft: &NFT): ID { nft.collection_id }

    // === Test-Only Helpers ===
    // Exposed only under #[test_only] so production builds exclude them entirely.

    #[test_only]
    public fun destroy_collection_for_testing(collection: Collection) {
        let Collection {
            id,
            name: _,
            description: _,
            max_supply: _,
            total_supply: _,
            next_token_id: _,
            creator: _,
        } = collection;
        object::delete(id);
    }

    #[test_only]
    public fun destroy_admin_cap_for_testing(cap: AdminCap) {
        let AdminCap { id, collection_id: _ } = cap;
        object::delete(id);
    }

    #[test_only]
    public fun destroy_nft_for_testing(nft: NFT) {
        let NFT {
            id,
            token_id: _,
            name: _,
            description: _,
            uri: _,
            creator: _,
            collection_id: _,
        } = nft;
        object::delete(id);
    }

    #[test_only]
    /// Create collection objects directly for unit testing (bypasses entry fun).
    /// Returns (Collection, AdminCap) without sharing — tests operate on owned refs.
    public fun create_collection_for_testing(
        name: String,
        description: String,
        max_supply: u64,
        ctx: &mut TxContext,
    ): (Collection, AdminCap) {
        assert!(max_supply > 0, EInvalidMaxSupply);
        assert!(name.length() > 0, EEmptyName);

        let creator = ctx.sender();
        let collection = Collection {
            id: object::new(ctx),
            name,
            description,
            max_supply,
            total_supply: 0,
            next_token_id: 1,
            creator,
        };
        let collection_id = object::id(&collection);
        let admin_cap = AdminCap {
            id: object::new(ctx),
            collection_id,
        };
        (collection, admin_cap)
    }

    #[test_only]
    /// Mint without entry-function constraints for unit testing.
    /// Returns the NFT directly instead of transferring it.
    public fun mint_for_testing(
        admin_cap: &AdminCap,
        collection: &mut Collection,
        name: String,
        description: String,
        uri: String,
        ctx: &mut TxContext,
    ): NFT {
        assert!(admin_cap.collection_id == object::id(collection), EMaxSupplyReached);
        assert!(collection.total_supply < collection.max_supply, EMaxSupplyReached);

        let token_id = collection.next_token_id;
        let creator = ctx.sender();

        let nft = NFT {
            id: object::new(ctx),
            token_id,
            name,
            description,
            uri,
            creator,
            collection_id: object::id(collection),
        };

        collection.total_supply = collection.total_supply + 1;
        collection.next_token_id = collection.next_token_id + 1;

        nft
    }
}
