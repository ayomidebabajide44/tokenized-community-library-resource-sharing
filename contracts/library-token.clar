;; Library Token Contract
;; A fungible token system for community library resource sharing
;; Implements SIP-010 standard for fungible tokens

;; Token Trait (SIP-010 Interface)
(define-fungible-token library-token)

;; Constants
(define-constant contract-owner tx-sender)
(define-constant token-name "Library Share Token")
(define-constant token-symbol "LST")
(define-constant token-decimals u6)
(define-constant max-supply u1000000000000) ;; 1 million tokens with 6 decimals

;; Error constants
(define-constant err-owner-only (err u100))
(define-constant err-not-token-owner (err u101))
(define-constant err-insufficient-balance (err u102))
(define-constant err-invalid-recipient (err u103))
(define-constant err-max-supply-exceeded (err u104))
(define-constant err-invalid-amount (err u105))
(define-constant err-unauthorized-minter (err u106))
(define-constant err-already-authorized (err u107))
(define-constant err-not-authorized (err u108))

;; Data variables
(define-data-var total-supply uint u0)
(define-data-var token-uri (optional (string-utf8 256)) none)
(define-data-var minting-enabled bool true)

;; Data maps
(define-map authorized-minters principal bool)
(define-map token-balances principal uint)
(define-map allowances {owner: principal, spender: principal} uint)
(define-map minting-history
    uint
    {
        recipient: principal,
        amount: uint,
        minter: principal,
        timestamp: uint,
        reason: (string-ascii 100)
    }
)
(define-map burning-history
    uint
    {
        burner: principal,
        amount: uint,
        timestamp: uint,
        reason: (string-ascii 100)
    }
)
(define-map user-rewards
    principal
    {
        total-earned: uint,
        total-spent: uint,
        participation-score: uint,
        last-reward-block: uint
    }
)

;; Data variables for tracking
(define-data-var next-mint-id uint u1)
(define-data-var next-burn-id uint u1)
(define-data-var reward-pool uint u0)
(define-data-var daily-mint-limit uint u10000000000) ;; 10,000 tokens per day

;; Private functions
(define-private (is-contract-owner)
    (is-eq tx-sender contract-owner)
)

(define-private (is-authorized-minter (minter principal))
    (or (is-contract-owner)
        (default-to false (map-get? authorized-minters minter))
    )
)

;; SIP-010 Standard Functions

;; Get the token name
(define-read-only (get-name)
    (ok token-name)
)

;; Get the token symbol
(define-read-only (get-symbol)
    (ok token-symbol)
)

;; Get the number of decimals
(define-read-only (get-decimals)
    (ok token-decimals)
)

;; Get the total supply of tokens
(define-read-only (get-total-supply)
    (ok (ft-get-supply library-token))
)

;; Get the token URI
(define-read-only (get-token-uri)
    (ok (var-get token-uri))
)

;; Get balance of a principal
(define-read-only (get-balance (account principal))
    (ok (ft-get-balance library-token account))
)

;; Transfer tokens
(define-public (transfer (amount uint) (sender principal) (recipient principal) (memo (optional (buff 34))))
    (begin
        (asserts! (is-eq tx-sender sender) err-not-token-owner)
        (asserts! (> amount u0) err-invalid-amount)
        (try! (ft-transfer? library-token amount sender recipient))
        (print {action: "transfer", sender: sender, recipient: recipient, amount: amount, memo: memo})
        (ok true)
    )
)

;; Public functions

;; Initialize the contract (owner only)
(define-public (initialize (initial-supply uint) (initial-uri (optional (string-utf8 256))))
    (begin
        (asserts! (is-contract-owner) err-owner-only)
        (asserts! (<= initial-supply max-supply) err-max-supply-exceeded)
        (try! (ft-mint? library-token initial-supply contract-owner))
        (var-set token-uri initial-uri)
        (var-set total-supply initial-supply)
        (ok true)
    )
)

;; Mint new tokens (authorized minters only)
(define-public (mint (amount uint) (recipient principal) (reason (string-ascii 100)))
    (let (
        (current-supply (ft-get-supply library-token))
        (mint-id (var-get next-mint-id))
    )
        (asserts! (is-authorized-minter tx-sender) err-unauthorized-minter)
        (asserts! (var-get minting-enabled) err-not-authorized)
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (<= (+ current-supply amount) max-supply) err-max-supply-exceeded)
        
        (try! (ft-mint? library-token amount recipient))
        
        (map-set minting-history
            mint-id
            {
                recipient: recipient,
                amount: amount,
                minter: tx-sender,
                timestamp: burn-block-height,
                reason: reason
            }
        )
        
        (var-set next-mint-id (+ mint-id u1))
        (var-set total-supply (+ (var-get total-supply) amount))
        
        (print {action: "mint", recipient: recipient, amount: amount, minter: tx-sender, reason: reason})
        (ok mint-id)
    )
)

;; Burn tokens
(define-public (burn (amount uint) (reason (string-ascii 100)))
    (let (
        (burn-id (var-get next-burn-id))
        (sender-balance (ft-get-balance library-token tx-sender))
    )
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (>= sender-balance amount) err-insufficient-balance)
        
        (try! (ft-burn? library-token amount tx-sender))
        
        (map-set burning-history
            burn-id
            {
                burner: tx-sender,
                amount: amount,
                timestamp: burn-block-height,
                reason: reason
            }
        )
        
        (var-set next-burn-id (+ burn-id u1))
        (var-set total-supply (- (var-get total-supply) amount))
        
        (print {action: "burn", burner: tx-sender, amount: amount, reason: reason})
        (ok burn-id)
    )
)

;; Add authorized minter
(define-public (add-minter (minter principal))
    (begin
        (asserts! (is-contract-owner) err-owner-only)
        (asserts! (is-none (map-get? authorized-minters minter)) err-already-authorized)
        (map-set authorized-minters minter true)
        (ok true)
    )
)

;; Remove authorized minter
(define-public (remove-minter (minter principal))
    (begin
        (asserts! (is-contract-owner) err-owner-only)
        (map-delete authorized-minters minter)
        (ok true)
    )
)

;; Enable/disable minting
(define-public (set-minting-enabled (enabled bool))
    (begin
        (asserts! (is-contract-owner) err-owner-only)
        (var-set minting-enabled enabled)
        (ok true)
    )
)

;; Update token URI
(define-public (set-token-uri (new-uri (optional (string-utf8 256))))
    (begin
        (asserts! (is-contract-owner) err-owner-only)
        (var-set token-uri new-uri)
        (ok true)
    )
)

;; Reward users for participation
(define-public (reward-user (user principal) (amount uint) (activity (string-ascii 100)))
    (let (
        (current-rewards (default-to {total-earned: u0, total-spent: u0, participation-score: u0, last-reward-block: u0}
                                    (map-get? user-rewards user)))
        (new-rewards (merge current-rewards {
            total-earned: (+ (get total-earned current-rewards) amount),
            participation-score: (+ (get participation-score current-rewards) u1),
            last-reward-block: burn-block-height
        }))
    )
        (asserts! (is-authorized-minter tx-sender) err-unauthorized-minter)
        (try! (mint amount user activity))
        (map-set user-rewards user new-rewards)
        (ok true)
    )
)

;; Spend tokens (deduct from user rewards tracking)
(define-public (spend-tokens (amount uint) (purpose (string-ascii 100)))
    (let (
        (current-rewards (default-to {total-earned: u0, total-spent: u0, participation-score: u0, last-reward-block: u0}
                                    (map-get? user-rewards tx-sender)))
        (new-rewards (merge current-rewards {
            total-spent: (+ (get total-spent current-rewards) amount)
        }))
    )
        (try! (burn amount purpose))
        (map-set user-rewards tx-sender new-rewards)
        (ok true)
    )
)

;; Read-only functions

;; Check if principal is authorized minter
(define-read-only (is-minter (minter principal))
    (is-authorized-minter minter)
)

;; Get minting history
(define-read-only (get-mint-history (mint-id uint))
    (map-get? minting-history mint-id)
)

;; Get burning history
(define-read-only (get-burn-history (burn-id uint))
    (map-get? burning-history burn-id)
)

;; Get user reward info
(define-read-only (get-user-rewards (user principal))
    (map-get? user-rewards user)
)

;; Get contract info
(define-read-only (get-contract-info)
    {
        total-supply: (ft-get-supply library-token),
        max-supply: max-supply,
        minting-enabled: (var-get minting-enabled),
        next-mint-id: (var-get next-mint-id),
        next-burn-id: (var-get next-burn-id),
        reward-pool: (var-get reward-pool)
    }
)

;; Check token allowance
(define-read-only (get-allowance (owner principal) (spender principal))
    (default-to u0 (map-get? allowances {owner: owner, spender: spender}))
)

;; Approve spending allowance
(define-public (approve (spender principal) (amount uint))
    (begin
        (map-set allowances {owner: tx-sender, spender: spender} amount)
        (print {action: "approve", owner: tx-sender, spender: spender, amount: amount})
        (ok true)
    )
)

;; Transfer from allowance
(define-public (transfer-from (amount uint) (owner principal) (recipient principal) (memo (optional (buff 34))))
    (let (
        (allowance-key {owner: owner, spender: tx-sender})
        (current-allowance (default-to u0 (map-get? allowances allowance-key)))
    )
        (asserts! (>= current-allowance amount) err-insufficient-balance)
        (try! (ft-transfer? library-token amount owner recipient))
        (map-set allowances allowance-key (- current-allowance amount))
        (print {action: "transfer-from", owner: owner, recipient: recipient, amount: amount, spender: tx-sender, memo: memo})
        (ok true)
    )
)


;; title: library-token
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

