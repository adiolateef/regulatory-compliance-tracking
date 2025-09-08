;; compliance-token
;; SIP-010 compliant fungible token for regulatory compliance incentives
;; Rewards entities for maintaining good compliance scores and completing remediation actions

;; SIP-010 Compatible Fungible Token (without external trait dependency)

;; Token definition
(define-fungible-token compliance-token)

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-token-owner (err u101))
(define-constant err-insufficient-balance (err u102))
(define-constant err-invalid-recipient (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-not-authorized (err u105))
(define-constant err-already-claimed (err u106))
(define-constant err-invalid-compliance-score (err u107))
(define-constant err-mint-limit-exceeded (err u108))
(define-constant err-not-found (err u109))

(define-constant token-name "Compliance Token")
(define-constant token-symbol "COMP")
(define-constant token-decimals u6)
(define-constant max-supply u1000000000000) ;; 1 million tokens with 6 decimals
(define-constant base-reward u1000000) ;; 1 COMP token with 6 decimals
(define-constant min-compliance-score u60) ;; Minimum 60% compliance score for rewards

;; Data Variables
(define-data-var total-supply uint u0)
(define-data-var token-uri (optional (string-utf8 256)) none)
(define-data-var reward-multiplier uint u100) ;; 100% base multiplier
(define-data-var reward-pool uint u100000000000) ;; 100k tokens reserved for rewards
(define-data-var staking-enabled bool true)

;; Data Maps
(define-map token-balances principal uint)
(define-map token-allowances { owner: principal, spender: principal } uint)
(define-map compliance-rewards
    { entity: (string-ascii 100) }
    {
        last-claim-height: uint,
        total-claimed: uint,
        compliance-score: uint,
        eligible: bool
    }
)

(define-map staked-tokens
    { staker: principal }
    {
        amount: uint,
        stake-height: uint,
        lock-period: uint,
        reward-rate: uint
    }
)

(define-map authorized-minters
    { minter: principal }
    {
        authorized: bool,
        mint-limit: uint,
        minted-amount: uint
    }
)

;; Private Functions

(define-private (get-balance-uint (account principal))
    (default-to u0 (map-get? token-balances account))
)

(define-private (set-balance (account principal) (amount uint))
    (map-set token-balances account amount)
)

(define-private (calculate-compliance-reward (compliance-score uint) (entity-events uint))
    (let (
        (base-amount base-reward)
        (score-multiplier (if (>= compliance-score u90) u150
                          (if (>= compliance-score u80) u120
                          (if (>= compliance-score u70) u100 u50))))
        (activity-bonus (if (> entity-events u10) u110 u100))
    )
        (/ (* base-amount score-multiplier activity-bonus) u10000)
    )
)

(define-private (calculate-staking-reward (staked-amount uint) (blocks-staked uint) (reward-rate uint))
    (/ (* staked-amount blocks-staked reward-rate) u1000000)
)

(define-private (is-authorized-minter (minter principal))
    (match (map-get? authorized-minters { minter: minter })
        minter-info (get authorized minter-info)
        false
    )
)

;; SIP-010 Standard Functions

(define-public (transfer (amount uint) (from principal) (to principal) (memo (optional (buff 34))))
    (begin
        (asserts! (or (is-eq tx-sender from) (is-eq contract-caller from)) err-not-token-owner)
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (not (is-eq from to)) err-invalid-recipient)
        (asserts! (>= (get-balance-uint from) amount) err-insufficient-balance)
        
        (set-balance from (- (get-balance-uint from) amount))
        (set-balance to (+ (get-balance-uint to) amount))
        
        (print {
            type: "transfer",
            from: from,
            to: to,
            amount: amount,
            memo: memo
        })
        (ok true)
    )
)

(define-read-only (get-name)
    (ok token-name)
)

(define-read-only (get-symbol)
    (ok token-symbol)
)

(define-read-only (get-decimals)
    (ok token-decimals)
)

(define-read-only (get-balance (account principal))
    (ok (get-balance-uint account))
)

(define-read-only (get-total-supply)
    (ok (var-get total-supply))
)

(define-read-only (get-token-uri)
    (ok (var-get token-uri))
)

;; Extended Functionality

(define-public (mint (recipient principal) (amount uint))
    (let (
        (current-supply (var-get total-supply))
        (new-supply (+ current-supply amount))
    )
        (asserts! (is-authorized-minter tx-sender) err-not-authorized)
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (<= new-supply max-supply) err-mint-limit-exceeded)
        
        (set-balance recipient (+ (get-balance-uint recipient) amount))
        (var-set total-supply new-supply)
        
        ;; Update minter's minted amount
        (let ((minter-data (unwrap-panic (map-get? authorized-minters { minter: tx-sender }))))
            (map-set authorized-minters
                { minter: tx-sender }
                (merge minter-data { minted-amount: (+ (get minted-amount minter-data) amount) })
            )
        )
        
        (print {
            type: "mint",
            recipient: recipient,
            amount: amount
        })
        (ok true)
    )
)

(define-public (authorize-minter (minter principal) (mint-limit uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set authorized-minters
            { minter: minter }
            {
                authorized: true,
                mint-limit: mint-limit,
                minted-amount: u0
            }
        )
        (ok true)
    )
)

(define-public (claim-compliance-reward (entity (string-ascii 100)) (compliance-score uint) (entity-events uint))
    (let (
        (reward-amount (calculate-compliance-reward compliance-score entity-events))
        (current-rewards (default-to 
            { last-claim-height: u0, total-claimed: u0, compliance-score: u0, eligible: false }
            (map-get? compliance-rewards { entity: entity })
        ))
    )
        (asserts! (>= compliance-score min-compliance-score) err-invalid-compliance-score)
        (asserts! (> (- block-height (get last-claim-height current-rewards)) u144) err-already-claimed) ;; 1 day cooldown
        (asserts! (<= reward-amount (var-get reward-pool)) err-insufficient-balance)
        
        ;; Mint reward tokens to tx-sender
        (try! (mint tx-sender reward-amount))
        
        ;; Update reward pool
        (var-set reward-pool (- (var-get reward-pool) reward-amount))
        
        ;; Update reward tracking
        (map-set compliance-rewards
            { entity: entity }
            {
                last-claim-height: block-height,
                total-claimed: (+ (get total-claimed current-rewards) reward-amount),
                compliance-score: compliance-score,
                eligible: true
            }
        )
        
        (print {
            type: "compliance-reward",
            entity: entity,
            recipient: tx-sender,
            amount: reward-amount,
            compliance-score: compliance-score
        })
        (ok reward-amount)
    )
)

(define-public (stake-tokens (amount uint) (lock-period uint))
    (let (
        (current-balance (get-balance-uint tx-sender))
        (reward-rate (if (>= lock-period u1008) u200 ;; 1 week = 200% APR
                     (if (>= lock-period u144) u150 ;; 1 day = 150% APR
                     u100))) ;; Default = 100% APR
    )
        (asserts! (var-get staking-enabled) err-not-authorized)
        (asserts! (>= current-balance amount) err-insufficient-balance)
        (asserts! (> amount u0) err-invalid-amount)
        (asserts! (>= lock-period u144) err-invalid-amount) ;; Minimum 1 day lock
        
        ;; Transfer tokens to staking (reduce user balance)
        (set-balance tx-sender (- current-balance amount))
        
        ;; Record staking information
        (map-set staked-tokens
            { staker: tx-sender }
            {
                amount: amount,
                stake-height: block-height,
                lock-period: lock-period,
                reward-rate: reward-rate
            }
        )
        
        (print {
            type: "stake",
            staker: tx-sender,
            amount: amount,
            lock-period: lock-period,
            reward-rate: reward-rate
        })
        (ok true)
    )
)

(define-public (unstake-tokens)
    (let (
        (stake-data (unwrap! (map-get? staked-tokens { staker: tx-sender }) err-not-found))
        (staked-amount (get amount stake-data))
        (stake-height (get stake-height stake-data))
        (lock-period (get lock-period stake-data))
        (reward-rate (get reward-rate stake-data))
        (blocks-staked (- block-height stake-height))
        (can-unstake (>= blocks-staked lock-period))
        (staking-reward (calculate-staking-reward staked-amount blocks-staked reward-rate))
    )
        (asserts! can-unstake err-not-authorized) ;; Still in lock period
        
        ;; Return staked tokens plus rewards
        (set-balance tx-sender (+ (get-balance-uint tx-sender) staked-amount staking-reward))
        
        ;; Mint staking rewards
        (var-set total-supply (+ (var-get total-supply) staking-reward))
        
        ;; Remove from staking
        (map-delete staked-tokens { staker: tx-sender })
        
        (print {
            type: "unstake",
            staker: tx-sender,
            staked-amount: staked-amount,
            reward: staking-reward,
            blocks-staked: blocks-staked
        })
        (ok (+ staked-amount staking-reward))
    )
)

(define-public (set-token-uri (new-uri (optional (string-utf8 256))))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set token-uri new-uri)
        (ok true)
    )
)

(define-public (set-reward-multiplier (new-multiplier uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= new-multiplier u500) err-invalid-amount) ;; Max 500% multiplier
        (var-set reward-multiplier new-multiplier)
        (ok true)
    )
)

(define-public (toggle-staking)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set staking-enabled (not (var-get staking-enabled)))
        (ok (var-get staking-enabled))
    )
)

;; Read-only functions

(define-read-only (get-compliance-rewards (entity (string-ascii 100)))
    (map-get? compliance-rewards { entity: entity })
)

(define-read-only (get-staked-tokens (staker principal))
    (map-get? staked-tokens { staker: staker })
)

(define-read-only (get-minter-info (minter principal))
    (map-get? authorized-minters { minter: minter })
)

(define-read-only (get-reward-pool)
    (var-get reward-pool)
)

(define-read-only (is-staking-enabled)
    (var-get staking-enabled)
)

(define-read-only (get-reward-multiplier)
    (var-get reward-multiplier)
)
