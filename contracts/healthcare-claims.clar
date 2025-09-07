;; Healthcare Data Management System - Insurance Claims Processing
;; A comprehensive smart contract for managing healthcare insurance claims with verification and audit trails

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_CLAIM_NOT_FOUND (err u101))
(define-constant ERR_INVALID_CLAIM_DATA (err u102))
(define-constant ERR_CLAIM_ALREADY_PROCESSED (err u103))
(define-constant ERR_POLICY_NOT_FOUND (err u104))
(define-constant ERR_POLICY_EXPIRED (err u105))
(define-constant ERR_INSUFFICIENT_COVERAGE (err u106))
(define-constant ERR_INVALID_AMOUNT (err u107))
(define-constant ERR_FRAUD_DETECTED (err u108))

;; Claim Status Constants
(define-constant STATUS_SUBMITTED u1)
(define-constant STATUS_VERIFIED u2)
(define-constant STATUS_APPROVED u3)
(define-constant STATUS_DENIED u4)
(define-constant STATUS_PAID u5)

;; Role Constants
(define-constant ROLE_ADMIN u1)
(define-constant ROLE_PROVIDER u2)
(define-constant ROLE_INSURER u3)
(define-constant ROLE_AUDITOR u4)

;; Data Variables
(define-data-var next-claim-id uint u1)
(define-data-var total-claims-processed uint u0)
(define-data-var total-amount-paid uint u0)
(define-data-var contract-active bool true)

;; Data Maps

;; Store claim information
(define-map claims
  { claim-id: uint }
  {
    patient-id-hash: (string-ascii 64),
    provider-id-hash: (string-ascii 64),
    policy-number: (string-ascii 32),
    claim-amount: uint,
    approved-amount: uint,
    treatment-description: (string-ascii 256),
    diagnosis-code: (string-ascii 16),
    treatment-date: uint,
    submission-date: uint,
    status: uint,
    submitter: principal,
    approver: (optional principal),
    notes: (string-ascii 512)
  }
)

;; Store insurance policy information
(define-map insurance-policies
  { policy-number: (string-ascii 32) }
  {
    patient-id-hash: (string-ascii 64),
    coverage-limit: uint,
    deductible: uint,
    coverage-percentage: uint,
    policy-start: uint,
    policy-end: uint,
    is-active: bool
  }
)

;; Track user roles and permissions
(define-map user-roles
  { user: principal }
  { role: uint, is-active: bool }
)

;; Store audit trail for all claim actions
(define-map audit-trail
  { claim-id: uint, action-id: uint }
  {
    action-type: (string-ascii 32),
    performer: principal,
    timestamp: uint,
    details: (string-ascii 512),
    old-status: uint,
    new-status: uint
  }
)

;; Track action counters for each claim
(define-map claim-action-counters
  { claim-id: uint }
  { next-action-id: uint }
)

;; Track provider statistics
(define-map provider-stats
  { provider-id-hash: (string-ascii 64) }
  {
    total-claims: uint,
    total-amount-claimed: uint,
    total-amount-approved: uint,
    fraud-flags: uint,
    last-claim-date: uint
  }
)

;; Private Functions

;; Check if user has required role
(define-private (has-role (user principal) (required-role uint))
  (match (map-get? user-roles { user: user })
    user-data (and (is-eq (get role user-data) required-role) (get is-active user-data))
    false
  )
)

;; Validate claim data
(define-private (is-valid-claim-data
    (patient-id-hash (string-ascii 64))
    (provider-id-hash (string-ascii 64))
    (policy-number (string-ascii 32))
    (claim-amount uint)
    (treatment-description (string-ascii 256))
  )
  (and
    (> (len patient-id-hash) u0)
    (> (len provider-id-hash) u0)
    (> (len policy-number) u0)
    (> claim-amount u0)
    (> (len treatment-description) u0)
  )
)

;; Check policy validity and coverage
(define-private (verify-policy-coverage (policy-number (string-ascii 32)) (claim-amount uint) (current-time uint))
  (match (map-get? insurance-policies { policy-number: policy-number })
    policy-data
    (if (and
          (get is-active policy-data)
          (>= current-time (get policy-start policy-data))
          (<= current-time (get policy-end policy-data))
          (<= claim-amount (get coverage-limit policy-data))
        )
        (ok policy-data)
        (err ERR_INSUFFICIENT_COVERAGE)
    )
    (err ERR_POLICY_NOT_FOUND)
  )
)

;; Calculate approved amount based on policy terms
(define-private (calculate-approved-amount (claim-amount uint) (policy-data (tuple (patient-id-hash (string-ascii 64)) (coverage-limit uint) (deductible uint) (coverage-percentage uint) (policy-start uint) (policy-end uint) (is-active bool))))
  (let
    (
      (amount-after-deductible (if (>= claim-amount (get deductible policy-data))
                                 (- claim-amount (get deductible policy-data))
                                 u0))
      (coverage-amount (* amount-after-deductible (get coverage-percentage policy-data)))
    )
    (/ coverage-amount u100)
  )
)

;; Add audit trail entry
(define-private (add-audit-entry
    (claim-id uint)
    (action-type (string-ascii 32))
    (details (string-ascii 512))
    (old-status uint)
    (new-status uint)
  )
  (let
    (
      (current-counter (default-to u0 (get next-action-id (map-get? claim-action-counters { claim-id: claim-id }))))
      (new-counter (+ current-counter u1))
    )
    (map-set audit-trail
      { claim-id: claim-id, action-id: new-counter }
      {
        action-type: action-type,
        performer: tx-sender,
        timestamp: stacks-block-height,
        details: details,
        old-status: old-status,
        new-status: new-status
      }
    )
    (map-set claim-action-counters
      { claim-id: claim-id }
      { next-action-id: new-counter }
    )
    (ok true)
  )
)

;; Update provider statistics
(define-private (update-provider-stats
    (provider-id-hash (string-ascii 64))
    (claim-amount uint)
    (approved-amount uint)
    (is-approved bool)
  )
  (let
    (
      (current-stats (default-to
        { total-claims: u0, total-amount-claimed: u0, total-amount-approved: u0, fraud-flags: u0, last-claim-date: u0 }
        (map-get? provider-stats { provider-id-hash: provider-id-hash })
      ))
      (new-stats {
        total-claims: (+ (get total-claims current-stats) u1),
        total-amount-claimed: (+ (get total-amount-claimed current-stats) claim-amount),
        total-amount-approved: (+ (get total-amount-approved current-stats) (if is-approved approved-amount u0)),
        fraud-flags: (get fraud-flags current-stats),
        last-claim-date: stacks-block-height
      })
    )
    (map-set provider-stats { provider-id-hash: provider-id-hash } new-stats)
  )
)

;; Public Functions

;; Initialize contract (only owner)
(define-public (initialize-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (map-set user-roles { user: CONTRACT_OWNER } { role: ROLE_ADMIN, is-active: true })
    (ok true)
  )
)

;; Set user role (admin only)
(define-public (set-user-role (user principal) (role uint))
  (begin
    (asserts! (has-role tx-sender ROLE_ADMIN) ERR_NOT_AUTHORIZED)
    (asserts! (var-get contract-active) ERR_NOT_AUTHORIZED)
    (map-set user-roles { user: user } { role: role, is-active: true })
    (ok true)
  )
)

;; Register insurance policy (admin or insurer only)
(define-public (register-policy
    (policy-number (string-ascii 32))
    (patient-id-hash (string-ascii 64))
    (coverage-limit uint)
    (deductible uint)
    (coverage-percentage uint)
    (policy-start uint)
    (policy-end uint)
  )
  (begin
    (asserts! (or (has-role tx-sender ROLE_ADMIN) (has-role tx-sender ROLE_INSURER)) ERR_NOT_AUTHORIZED)
    (asserts! (var-get contract-active) ERR_NOT_AUTHORIZED)
    (asserts! (and (> coverage-limit u0) (<= coverage-percentage u100)) ERR_INVALID_CLAIM_DATA)
    (map-set insurance-policies
      { policy-number: policy-number }
      {
        patient-id-hash: patient-id-hash,
        coverage-limit: coverage-limit,
        deductible: deductible,
        coverage-percentage: coverage-percentage,
        policy-start: policy-start,
        policy-end: policy-end,
        is-active: true
      }
    )
    (ok true)
  )
)

;; Submit new insurance claim (provider only)
(define-public (submit-claim
    (patient-id-hash (string-ascii 64))
    (provider-id-hash (string-ascii 64))
    (policy-number (string-ascii 32))
    (claim-amount uint)
    (treatment-description (string-ascii 256))
    (diagnosis-code (string-ascii 16))
    (treatment-date uint)
  )
  (let
    (
      (claim-id (var-get next-claim-id))
      (current-time stacks-block-height)
    )
    (asserts! (has-role tx-sender ROLE_PROVIDER) ERR_NOT_AUTHORIZED)
    (asserts! (var-get contract-active) ERR_NOT_AUTHORIZED)
    (asserts! (is-valid-claim-data patient-id-hash provider-id-hash policy-number claim-amount treatment-description) ERR_INVALID_CLAIM_DATA)
    
    ;; Store claim data
    (map-set claims
      { claim-id: claim-id }
      {
        patient-id-hash: patient-id-hash,
        provider-id-hash: provider-id-hash,
        policy-number: policy-number,
        claim-amount: claim-amount,
        approved-amount: u0,
        treatment-description: treatment-description,
        diagnosis-code: diagnosis-code,
        treatment-date: treatment-date,
        submission-date: current-time,
        status: STATUS_SUBMITTED,
        submitter: tx-sender,
        approver: none,
        notes: ""
      }
    )
    
    ;; Update claim counter
    (var-set next-claim-id (+ claim-id u1))
    (var-set total-claims-processed (+ (var-get total-claims-processed) u1))
    
    ;; Add audit trail entry
    (unwrap! (add-audit-entry claim-id "CLAIM_SUBMITTED" "New claim submitted for processing" u0 STATUS_SUBMITTED) ERR_INVALID_CLAIM_DATA)
    
    ;; Update provider statistics
    (update-provider-stats provider-id-hash claim-amount u0 false)
    
    (ok claim-id)
  )
)

;; Verify claim (insurer only)
(define-public (verify-claim (claim-id uint))
  (let
    (
      (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
      (policy-verification (unwrap! (verify-policy-coverage 
                                     (get policy-number claim-data) 
                                     (get claim-amount claim-data) 
                                     stacks-block-height) ERR_POLICY_EXPIRED))
      (calculated-amount (calculate-approved-amount (get claim-amount claim-data) policy-verification))
      (updated-claim (merge claim-data { 
        status: STATUS_VERIFIED, 
        approved-amount: calculated-amount 
      }))
    )
    (asserts! (has-role tx-sender ROLE_INSURER) ERR_NOT_AUTHORIZED)
    (asserts! (var-get contract-active) ERR_NOT_AUTHORIZED)
    (asserts! (is-eq (get status claim-data) STATUS_SUBMITTED) ERR_CLAIM_ALREADY_PROCESSED)
    
    ;; Update claim status
    (map-set claims { claim-id: claim-id } updated-claim)
    
    ;; Add audit trail entry
    (unwrap! (add-audit-entry claim-id "CLAIM_VERIFIED" "Claim verified and amount calculated" STATUS_SUBMITTED STATUS_VERIFIED) ERR_INVALID_CLAIM_DATA)
    
    (ok calculated-amount)
  )
)

;; Approve or deny claim (insurer only)
(define-public (process-claim (claim-id uint) (approve bool) (notes (string-ascii 512)))
  (let
    (
      (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
      (new-status (if approve STATUS_APPROVED STATUS_DENIED))
      (updated-claim (merge claim-data { 
        status: new-status, 
        approver: (some tx-sender),
        notes: notes
      }))
    )
    (asserts! (has-role tx-sender ROLE_INSURER) ERR_NOT_AUTHORIZED)
    (asserts! (var-get contract-active) ERR_NOT_AUTHORIZED)
    (asserts! (is-eq (get status claim-data) STATUS_VERIFIED) ERR_CLAIM_ALREADY_PROCESSED)
    
    ;; Update claim status
    (map-set claims { claim-id: claim-id } updated-claim)
    
    ;; Add audit trail entry
    (unwrap! (add-audit-entry 
              claim-id 
              (if approve "CLAIM_APPROVED" "CLAIM_DENIED")
              notes
              STATUS_VERIFIED 
              new-status) ERR_INVALID_CLAIM_DATA)
    
    ;; Update provider statistics if approved
    (if approve
      (update-provider-stats 
        (get provider-id-hash claim-data) 
        (get claim-amount claim-data) 
        (get approved-amount claim-data) 
        true)
      true
    )
    
    (ok new-status)
  )
)

;; Mark claim as paid (admin or insurer only)
(define-public (mark-claim-paid (claim-id uint))
  (let
    (
      (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
      (updated-claim (merge claim-data { status: STATUS_PAID }))
    )
    (asserts! (or (has-role tx-sender ROLE_ADMIN) (has-role tx-sender ROLE_INSURER)) ERR_NOT_AUTHORIZED)
    (asserts! (var-get contract-active) ERR_NOT_AUTHORIZED)
    (asserts! (is-eq (get status claim-data) STATUS_APPROVED) ERR_CLAIM_ALREADY_PROCESSED)
    
    ;; Update claim status
    (map-set claims { claim-id: claim-id } updated-claim)
    
    ;; Update total amount paid
    (var-set total-amount-paid (+ (var-get total-amount-paid) (get approved-amount claim-data)))
    
    ;; Add audit trail entry
    (unwrap! (add-audit-entry claim-id "CLAIM_PAID" "Payment processed for approved claim" STATUS_APPROVED STATUS_PAID) ERR_INVALID_CLAIM_DATA)
    
    (ok true)
  )
)

;; Read-only functions for querying data

;; Get claim information
(define-read-only (get-claim (claim-id uint))
  (map-get? claims { claim-id: claim-id })
)

;; Get policy information
(define-read-only (get-policy (policy-number (string-ascii 32)))
  (map-get? insurance-policies { policy-number: policy-number })
)

;; Get user role
(define-read-only (get-user-role (user principal))
  (map-get? user-roles { user: user })
)

;; Get provider statistics
(define-read-only (get-provider-stats (provider-id-hash (string-ascii 64)))
  (map-get? provider-stats { provider-id-hash: provider-id-hash })
)

;; Get audit trail entry
(define-read-only (get-audit-entry (claim-id uint) (action-id uint))
  (map-get? audit-trail { claim-id: claim-id, action-id: action-id })
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    next-claim-id: (var-get next-claim-id),
    total-claims-processed: (var-get total-claims-processed),
    total-amount-paid: (var-get total-amount-paid),
    contract-active: (var-get contract-active)
  }
)
