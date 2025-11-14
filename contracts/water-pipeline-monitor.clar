;; Water Pipeline Monitoring DAO
;; A decentralized system for community-driven water infrastructure monitoring
;; Citizens report pipeline issues, verify maintenance needs, and earn governance tokens

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-input (err u104))
(define-constant err-already-verified (err u105))
(define-constant err-cannot-self-verify (err u106))
(define-constant err-already-resolved (err u107))
(define-constant err-not-verified (err u108))
(define-constant err-maintenance-active (err u109))
(define-constant err-inactive-pipeline (err u110))

;; Severity levels for issues
(define-constant severity-low u1)
(define-constant severity-medium u2)
(define-constant severity-high u3)
(define-constant severity-critical u4)

;; Pipeline status codes
(define-constant status-active u1)
(define-constant status-maintenance u2)
(define-constant status-inactive u3)

;; Data Variables
(define-data-var pipeline-id-nonce uint u0)
(define-data-var report-id-nonce uint u0)
(define-data-var verification-threshold uint u3)
(define-data-var reporter-reward uint u100)
(define-data-var verifier-reward uint u25)
(define-data-var total-pipelines uint u0)
(define-data-var total-reports uint u0)
(define-data-var total-resolved-reports uint u0)

;; Data Maps

;; Pipeline segment registry
(define-map pipelines
  { pipeline-id: uint }
  {
    location-lat: int,
    location-lon: int,
    installation-date: uint,
    material-type: (string-ascii 50),
    diameter-mm: uint,
    length-meters: uint,
    last-inspection: uint,
    status: uint,
    registered-by: principal,
    registered-at: uint,
    total-issues: uint
  }
)

;; Issue reports submitted by community
(define-map issue-reports
  { report-id: uint }
  {
    pipeline-id: uint,
    reporter: principal,
    severity: uint,
    description: (string-utf8 500),
    location-lat: int,
    location-lon: int,
    reported-at: uint,
    verification-count: uint,
    is-verified: bool,
    is-resolved: bool,
    resolved-at: uint,
    maintenance-assigned: bool,
    assigned-to: (optional principal),
    assigned-at: uint,
    completed-at: uint
  }
)

;; Track which addresses verified which reports
(define-map verifications
  { report-id: uint, verifier: principal }
  { verified-at: uint }
)

;; Token balances for contributors
(define-map token-balances
  { holder: principal }
  { balance: uint }
)

;; Track maintenance work
(define-map maintenance-records
  { record-id: uint }
  {
    report-id: uint,
    pipeline-id: uint,
    contractor: principal,
    started-at: uint,
    completed-at: uint,
    cost-estimate: uint,
    notes: (string-utf8 300)
  }
)

(define-data-var maintenance-record-nonce uint u0)

;; Private Functions

(define-private (mint-tokens (recipient principal) (amount uint))
  (let
    (
      (current-balance (default-to u0 (get balance (map-get? token-balances { holder: recipient }))))
      (new-balance (+ current-balance amount))
    )
    (begin
      (map-set token-balances
        { holder: recipient }
        { balance: new-balance }
      )
      (ok new-balance)
    )
  )
)

(define-private (has-verified (report-id uint) (verifier principal))
  (is-some (map-get? verifications { report-id: report-id, verifier: verifier }))
)

;; Public Functions

;; Register a new pipeline segment
(define-public (register-pipeline 
  (location-lat int)
  (location-lon int)
  (installation-date uint)
  (material-type (string-ascii 50))
  (diameter-mm uint)
  (length-meters uint)
  )
  (let
    (
      (new-id (+ (var-get pipeline-id-nonce) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> diameter-mm u0) err-invalid-input)
    (asserts! (> length-meters u0) err-invalid-input)
    
    (map-set pipelines
      { pipeline-id: new-id }
      {
        location-lat: location-lat,
        location-lon: location-lon,
        installation-date: installation-date,
        material-type: material-type,
        diameter-mm: diameter-mm,
        length-meters: length-meters,
        last-inspection: stacks-block-height,
        status: status-active,
        registered-by: tx-sender,
        registered-at: stacks-block-height,
        total-issues: u0
      }
    )
    
    (var-set pipeline-id-nonce new-id)
    (var-set total-pipelines (+ (var-get total-pipelines) u1))
    (ok new-id)
  )
)

;; Report an issue with a pipeline
(define-public (report-issue
  (pipeline-id uint)
  (severity uint)
  (description (string-utf8 500))
  (location-lat int)
  (location-lon int)
  )
  (let
    (
      (new-report-id (+ (var-get report-id-nonce) u1))
      (pipeline-data (unwrap! (map-get? pipelines { pipeline-id: pipeline-id }) err-not-found))
    )
    (asserts! (>= severity severity-low) err-invalid-input)
    (asserts! (<= severity severity-critical) err-invalid-input)
    (asserts! (is-eq (get status pipeline-data) status-active) err-inactive-pipeline)
    
    (map-set issue-reports
      { report-id: new-report-id }
      {
        pipeline-id: pipeline-id,
        reporter: tx-sender,
        severity: severity,
        description: description,
        location-lat: location-lat,
        location-lon: location-lon,
        reported-at: stacks-block-height,
        verification-count: u0,
        is-verified: false,
        is-resolved: false,
        resolved-at: u0,
        maintenance-assigned: false,
        assigned-to: none,
        assigned-at: u0,
        completed-at: u0
      }
    )
    
    (map-set pipelines
      { pipeline-id: pipeline-id }
      (merge pipeline-data { total-issues: (+ (get total-issues pipeline-data) u1) })
    )
    
    (var-set report-id-nonce new-report-id)
    (var-set total-reports (+ (var-get total-reports) u1))
    (ok new-report-id)
  )
)

;; Verify a reported issue
(define-public (verify-issue (report-id uint))
  (let
    (
      (report-data (unwrap! (map-get? issue-reports { report-id: report-id }) err-not-found))
      (reporter (get reporter report-data))
      (current-verifications (get verification-count report-data))
      (new-verification-count (+ current-verifications u1))
      (threshold (var-get verification-threshold))
      (is-now-verified (>= new-verification-count threshold))
    )
    (asserts! (not (is-eq tx-sender reporter)) err-cannot-self-verify)
    (asserts! (not (has-verified report-id tx-sender)) err-already-verified)
    (asserts! (not (get is-resolved report-data)) err-already-resolved)
    
    (map-set verifications
      { report-id: report-id, verifier: tx-sender }
      { verified-at: stacks-block-height }
    )
    
    (map-set issue-reports
      { report-id: report-id }
      (merge report-data 
        { 
          verification-count: new-verification-count,
          is-verified: is-now-verified
        }
      )
    )
    
    (unwrap-panic (mint-tokens tx-sender (var-get verifier-reward)))
    
    (if is-now-verified
      (begin
        (unwrap-panic (mint-tokens reporter (var-get reporter-reward)))
        (ok { verified: true, rewarded: true })
      )
      (ok { verified: false, rewarded: false })
    )
  )
)

;; Assign maintenance to a contractor
(define-public (assign-maintenance
  (report-id uint)
  (contractor principal)
  (cost-estimate uint)
  (notes (string-utf8 300))
  )
  (let
    (
      (report-data (unwrap! (map-get? issue-reports { report-id: report-id }) err-not-found))
      (pipeline-id (get pipeline-id report-data))
      (pipeline-data (unwrap! (map-get? pipelines { pipeline-id: pipeline-id }) err-not-found))
      (new-record-id (+ (var-get maintenance-record-nonce) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (get is-verified report-data) err-not-verified)
    (asserts! (not (get is-resolved report-data)) err-already-resolved)
    (asserts! (not (get maintenance-assigned report-data)) err-maintenance-active)
    
    (map-set issue-reports
      { report-id: report-id }
      (merge report-data
        {
          maintenance-assigned: true,
          assigned-to: (some contractor),
          assigned-at: stacks-block-height
        }
      )
    )
    
    (map-set pipelines
      { pipeline-id: pipeline-id }
      (merge pipeline-data { status: status-maintenance })
    )
    
    (map-set maintenance-records
      { record-id: new-record-id }
      {
        report-id: report-id,
        pipeline-id: pipeline-id,
        contractor: contractor,
        started-at: stacks-block-height,
        completed-at: u0,
        cost-estimate: cost-estimate,
        notes: notes
      }
    )
    
    (var-set maintenance-record-nonce new-record-id)
    (ok new-record-id)
  )
)

;; Complete maintenance work
(define-public (complete-maintenance (report-id uint))
  (let
    (
      (report-data (unwrap! (map-get? issue-reports { report-id: report-id }) err-not-found))
      (pipeline-id (get pipeline-id report-data))
      (pipeline-data (unwrap! (map-get? pipelines { pipeline-id: pipeline-id }) err-not-found))
      (assigned-contractor (unwrap! (get assigned-to report-data) err-unauthorized))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender assigned-contractor)) err-unauthorized)
    (asserts! (get maintenance-assigned report-data) err-not-found)
    (asserts! (not (get is-resolved report-data)) err-already-resolved)
    
    (map-set issue-reports
      { report-id: report-id }
      (merge report-data
        {
          is-resolved: true,
          resolved-at: stacks-block-height,
          completed-at: stacks-block-height
        }
      )
    )
    
    (map-set pipelines
      { pipeline-id: pipeline-id }
      (merge pipeline-data 
        { 
          status: status-active,
          last-inspection: stacks-block-height
        }
      )
    )
    
    (var-set total-resolved-reports (+ (var-get total-resolved-reports) u1))
    (ok true)
  )
)

;; Update pipeline status
(define-public (update-pipeline-status (pipeline-id uint) (new-status uint))
  (let
    (
      (pipeline-data (unwrap! (map-get? pipelines { pipeline-id: pipeline-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (>= new-status status-active) err-invalid-input)
    (asserts! (<= new-status status-inactive) err-invalid-input)
    
    (map-set pipelines
      { pipeline-id: pipeline-id }
      (merge pipeline-data { status: new-status })
    )
    (ok true)
  )
)

;; Update verification threshold
(define-public (set-verification-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-threshold u0) err-invalid-input)
    (var-set verification-threshold new-threshold)
    (ok true)
  )
)

;; Update reporter reward amount
(define-public (set-reporter-reward (new-reward uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-reward u0) err-invalid-input)
    (var-set reporter-reward new-reward)
    (ok true)
  )
)

;; Update verifier reward amount
(define-public (set-verifier-reward (new-reward uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-reward u0) err-invalid-input)
    (var-set verifier-reward new-reward)
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-pipeline (pipeline-id uint))
  (map-get? pipelines { pipeline-id: pipeline-id })
)

(define-read-only (get-report (report-id uint))
  (map-get? issue-reports { report-id: report-id })
)

(define-read-only (get-token-balance (holder principal))
  (default-to u0 (get balance (map-get? token-balances { holder: holder })))
)

(define-read-only (get-verification-status (report-id uint) (verifier principal))
  (map-get? verifications { report-id: report-id, verifier: verifier })
)

(define-read-only (get-maintenance-record (record-id uint))
  (map-get? maintenance-records { record-id: record-id })
)

(define-read-only (get-verification-threshold)
  (var-get verification-threshold)
)

(define-read-only (get-reporter-reward)
  (var-get reporter-reward)
)

(define-read-only (get-verifier-reward)
  (var-get verifier-reward)
)

(define-read-only (get-total-pipelines)
  (var-get total-pipelines)
)

(define-read-only (get-total-reports)
  (var-get total-reports)
)

(define-read-only (get-total-resolved-reports)
  (var-get total-resolved-reports)
)

(define-read-only (get-pipeline-id-nonce)
  (var-get pipeline-id-nonce)
)

(define-read-only (get-report-id-nonce)
  (var-get report-id-nonce)
)

(define-read-only (get-contract-owner)
  contract-owner
)

;; title: water-pipeline-monitor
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

