;; audit-trail
;; Smart contract for maintaining immutable audit trails for regulatory compliance
;; Tracks compliance events, violations, and remediation actions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-expired (err u105))
(define-constant max-description-length u500)
(define-constant max-entity-name-length u100)

;; Data Maps
(define-map audit-records 
    { record-id: uint }
    {
        entity: (string-ascii 100),
        event-type: (string-ascii 50),
        description: (string-ascii 500),
        timestamp: uint,
        compliance-status: (string-ascii 20),
        severity: uint,
        auditor: principal,
        remediation-required: bool,
        remediation-deadline: (optional uint)
    }
)

(define-map entity-compliance-scores
    { entity: (string-ascii 100) }
    {
        total-events: uint,
        violations: uint,
        compliance-score: uint,
        last-audit: uint,
        status: (string-ascii 20)
    }
)

(define-map authorized-auditors
    { auditor: principal }
    {
        name: (string-ascii 100),
        authorized: bool,
        authorization-date: uint,
        specialization: (string-ascii 100)
    }
)

(define-map remediation-actions
    { action-id: uint }
    {
        record-id: uint,
        action-description: (string-ascii 500),
        assigned-to: principal,
        due-date: uint,
        completed: bool,
        completion-date: (optional uint),
        verification-required: bool
    }
)

;; Data Variables
(define-data-var next-record-id uint u1)
(define-data-var next-action-id uint u1)
(define-data-var compliance-threshold uint u80) ;; 80% compliance score threshold
(define-data-var audit-fee uint u1000000) ;; 1 STX in microSTX

;; Private Functions

(define-private (calculate-compliance-score (total-events uint) (violations uint))
    (if (is-eq total-events u0)
        u100 ;; Perfect score if no events
        (let ((compliance-rate (/ (* (- total-events violations) u100) total-events)))
            compliance-rate
        )
    )
)

(define-private (get-compliance-status (score uint))
    (if (>= score (var-get compliance-threshold))
        "compliant"
        "non-compliant"
    )
)

(define-private (is-authorized-auditor (auditor principal))
    (match (map-get? authorized-auditors { auditor: auditor })
        auditor-info (get authorized auditor-info)
        false
    )
)

(define-private (update-entity-score (entity (string-ascii 100)) (is-violation bool))
    (let (
        (current-data (default-to 
            { total-events: u0, violations: u0, compliance-score: u100, last-audit: block-height, status: "new" }
            (map-get? entity-compliance-scores { entity: entity })
        ))
        (new-total (+ (get total-events current-data) u1))
        (new-violations (if is-violation (+ (get violations current-data) u1) (get violations current-data)))
        (new-score (calculate-compliance-score new-total new-violations))
        (new-status (get-compliance-status new-score))
    )
        (map-set entity-compliance-scores
            { entity: entity }
            {
                total-events: new-total,
                violations: new-violations,
                compliance-score: new-score,
                last-audit: block-height,
                status: new-status
            }
        )
        (ok new-score)
    )
)

;; Public Functions

(define-public (authorize-auditor (auditor principal) (name (string-ascii 100)) (specialization (string-ascii 100)))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-none (map-get? authorized-auditors { auditor: auditor })) err-already-exists)
        (map-set authorized-auditors
            { auditor: auditor }
            {
                name: name,
                authorized: true,
                authorization-date: block-height,
                specialization: specialization
            }
        )
        (ok true)
    )
)

(define-public (revoke-auditor-authorization (auditor principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-some (map-get? authorized-auditors { auditor: auditor })) err-not-found)
        (map-set authorized-auditors
            { auditor: auditor }
            (merge (unwrap-panic (map-get? authorized-auditors { auditor: auditor }))
                   { authorized: false }
            )
        )
        (ok true)
    )
)

(define-public (create-audit-record 
    (entity (string-ascii 100))
    (event-type (string-ascii 50))
    (description (string-ascii 500))
    (compliance-status (string-ascii 20))
    (severity uint)
    (remediation-required bool)
    (remediation-deadline (optional uint))
)
    (let (
        (record-id (var-get next-record-id))
        (is-violation (or (is-eq compliance-status "violation") (is-eq compliance-status "non-compliant")))
    )
        (asserts! (is-authorized-auditor tx-sender) err-unauthorized)
        (asserts! (<= (len entity) max-entity-name-length) err-invalid-input)
        (asserts! (<= (len description) max-description-length) err-invalid-input)
        (asserts! (<= severity u10) err-invalid-input) ;; Severity scale 1-10
        
        (map-set audit-records
            { record-id: record-id }
            {
                entity: entity,
                event-type: event-type,
                description: description,
                timestamp: block-height,
                compliance-status: compliance-status,
                severity: severity,
                auditor: tx-sender,
                remediation-required: remediation-required,
                remediation-deadline: remediation-deadline
            }
        )
        
        (unwrap-panic (update-entity-score entity is-violation))
        (var-set next-record-id (+ record-id u1))
        
        ;; Create remediation action if required
        (if remediation-required
            (unwrap-panic (create-remediation-action record-id description (default-to (+ block-height u144) remediation-deadline)))
            u0
        )
        
        (ok record-id)
    )
)

(define-public (create-remediation-action 
    (record-id uint)
    (action-description (string-ascii 500))
    (due-date uint)
)
    (let (
        (action-id (var-get next-action-id))
    )
        (asserts! (is-some (map-get? audit-records { record-id: record-id })) err-not-found)
        (asserts! (> due-date block-height) err-invalid-input)
        
        (map-set remediation-actions
            { action-id: action-id }
            {
                record-id: record-id,
                action-description: action-description,
                assigned-to: tx-sender,
                due-date: due-date,
                completed: false,
                completion-date: none,
                verification-required: true
            }
        )
        
        (var-set next-action-id (+ action-id u1))
        (ok action-id)
    )
)

(define-public (complete-remediation-action (action-id uint))
    (let (
        (action-data (unwrap! (map-get? remediation-actions { action-id: action-id }) err-not-found))
    )
        (asserts! (is-eq tx-sender (get assigned-to action-data)) err-unauthorized)
        (asserts! (not (get completed action-data)) err-already-exists)
        
        (map-set remediation-actions
            { action-id: action-id }
            (merge action-data
                {
                    completed: true,
                    completion-date: (some block-height)
                }
            )
        )
        (ok true)
    )
)

(define-public (set-compliance-threshold (new-threshold uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= new-threshold u100) err-invalid-input)
        (var-set compliance-threshold new-threshold)
        (ok true)
    )
)

(define-public (set-audit-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set audit-fee new-fee)
        (ok true)
    )
)

;; Read-only Functions

(define-read-only (get-audit-record (record-id uint))
    (map-get? audit-records { record-id: record-id })
)

(define-read-only (get-entity-compliance (entity (string-ascii 100)))
    (map-get? entity-compliance-scores { entity: entity })
)

(define-read-only (get-auditor-info (auditor principal))
    (map-get? authorized-auditors { auditor: auditor })
)

(define-read-only (get-remediation-action (action-id uint))
    (map-get? remediation-actions { action-id: action-id })
)

(define-read-only (get-next-record-id)
    (var-get next-record-id)
)

(define-read-only (get-compliance-threshold)
    (var-get compliance-threshold)
)

(define-read-only (get-audit-fee)
    (var-get audit-fee)
)
