;; CodeRoyalty - Open Source Monetization Platform
;; A smart contract for distributing royalties to open source contributors

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-percentage (err u104))
(define-constant err-insufficient-funds (err u105))
(define-constant err-invalid-amount (err u106))
(define-constant err-project-inactive (err u107))
(define-constant err-no-contributors (err u108))
(define-constant err-already-claimed (err u109))

;; Data Variables
(define-data-var platform-fee-percentage uint u5) ;; 5% platform fee
(define-data-var total-projects uint u0)
(define-data-var total-revenue uint u0)
(define-data-var global-timestamp uint u0) ;; Manual timestamp counter

;; Data Maps
(define-map projects
  { project-id: uint }
  {
    name: (string-ascii 50),
    owner: principal,
    total-revenue: uint,
    total-withdrawn: uint,
    is-active: bool,
    created-at: uint
  }
)

(define-map contributors
  { project-id: uint, contributor: principal }
  {
    percentage: uint,
    total-earned: uint,
    total-claimed: uint,
    added-at: uint
  }
)

(define-map project-balances
  { project-id: uint }
  { balance: uint }
)

(define-map revenue-events
  { project-id: uint, event-id: uint }
  {
    amount: uint,
    timestamp: uint,
    from: principal
  }
)

(define-map project-event-counter
  { project-id: uint }
  { counter: uint }
)

;; Read-only functions
(define-read-only (get-project (project-id uint))
  (map-get? projects { project-id: project-id })
)

(define-read-only (get-contributor (project-id uint) (contributor principal))
  (map-get? contributors { project-id: project-id, contributor: contributor })
)

(define-read-only (get-project-balance (project-id uint))
  (default-to { balance: u0 }
    (map-get? project-balances { project-id: project-id }))
)

(define-read-only (get-platform-fee-percentage)
  (ok (var-get platform-fee-percentage))
)

(define-read-only (get-total-projects)
  (ok (var-get total-projects))
)

(define-read-only (get-total-revenue)
  (ok (var-get total-revenue))
)

(define-read-only (get-current-timestamp)
  (ok (var-get global-timestamp))
)

(define-read-only (calculate-claimable-amount (project-id uint) (contributor principal))
  (let
    (
      (contributor-data (unwrap! (get-contributor project-id contributor) (err err-not-found)))
      (project-balance-data (get-project-balance project-id))
      (contributor-percentage (get percentage contributor-data))
      (already-claimed (get total-claimed contributor-data))
      (total-earned (get total-earned contributor-data))
      (pending-amount (- total-earned already-claimed))
    )
    (ok pending-amount)
  )
)

;; Private functions
(define-private (calculate-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-percentage)) u100)
)

(define-private (get-event-counter (project-id uint))
  (default-to { counter: u0 }
    (map-get? project-event-counter { project-id: project-id }))
)

(define-private (increment-event-counter (project-id uint))
  (let
    (
      (current-counter (get counter (get-event-counter project-id)))
      (new-counter (+ current-counter u1))
    )
    (map-set project-event-counter
      { project-id: project-id }
      { counter: new-counter })
    new-counter
  )
)

(define-private (increment-timestamp)
  (let
    (
      (current-ts (var-get global-timestamp))
      (new-ts (+ current-ts u1))
    )
    (var-set global-timestamp new-ts)
    new-ts
  )
)

;; Public functions

;; Create a new project
(define-public (create-project (name (string-ascii 50)))
  (let
    (
      (project-id (+ (var-get total-projects) u1))
      (timestamp (increment-timestamp))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set projects
      { project-id: project-id }
      {
        name: name,
        owner: tx-sender,
        total-revenue: u0,
        total-withdrawn: u0,
        is-active: true,
        created-at: timestamp
      }
    )
    (map-set project-balances
      { project-id: project-id }
      { balance: u0 }
    )
    (var-set total-projects project-id)
    (ok project-id)
  )
)

;; Add or update contributor to a project
(define-public (add-contributor (project-id uint) (contributor principal) (percentage uint))
  (let
    (
      (project (unwrap! (get-project project-id) err-not-found))
      (timestamp (increment-timestamp))
    )
    (asserts! (is-eq tx-sender (get owner project)) err-unauthorized)
    (asserts! (get is-active project) err-project-inactive)
    (asserts! (<= percentage u100) err-invalid-percentage)
    
    (map-set contributors
      { project-id: project-id, contributor: contributor }
      {
        percentage: percentage,
        total-earned: u0,
        total-claimed: u0,
        added-at: timestamp
      }
    )
    (ok true)
  )
)

;; Update contributor percentage
(define-public (update-contributor-percentage (project-id uint) (contributor principal) (new-percentage uint))
  (let
    (
      (project (unwrap! (get-project project-id) err-not-found))
      (contributor-data (unwrap! (get-contributor project-id contributor) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner project)) err-unauthorized)
    (asserts! (<= new-percentage u100) err-invalid-percentage)
    
    (map-set contributors
      { project-id: project-id, contributor: contributor }
      (merge contributor-data { percentage: new-percentage })
    )
    (ok true)
  )
)

;; Receive payment for a project
(define-public (pay-project (project-id uint) (amount uint))
  (let
    (
      (project (unwrap! (get-project project-id) err-not-found))
      (platform-fee (calculate-platform-fee amount))
      (net-amount (- amount platform-fee))
      (current-balance (get balance (get-project-balance project-id)))
      (timestamp (increment-timestamp))
      (event-id (increment-event-counter project-id))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (get is-active project) err-project-inactive)
    
    ;; Transfer payment to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update project balance
    (map-set project-balances
      { project-id: project-id }
      { balance: (+ current-balance net-amount) }
    )
    
    ;; Update project total revenue
    (map-set projects
      { project-id: project-id }
      (merge project {
        total-revenue: (+ (get total-revenue project) net-amount)
      })
    )
    
    ;; Record revenue event
    (map-set revenue-events
      { project-id: project-id, event-id: event-id }
      {
        amount: amount,
        timestamp: timestamp,
        from: tx-sender
      }
    )
    
    ;; Update global revenue
    (var-set total-revenue (+ (var-get total-revenue) amount))
    
    (ok net-amount)
  )
)

;; Distribute earnings to contributors based on their percentages
(define-public (distribute-to-contributor (project-id uint) (contributor principal))
  (let
    (
      (project (unwrap! (get-project project-id) err-not-found))
      (contributor-data (unwrap! (get-contributor project-id contributor) err-not-found))
      (current-balance (get balance (get-project-balance project-id)))
      (contributor-percentage (get percentage contributor-data))
      (distribution-amount (/ (* current-balance contributor-percentage) u100))
    )
    (asserts! (is-eq tx-sender (get owner project)) err-unauthorized)
    (asserts! (> distribution-amount u0) err-invalid-amount)
    (asserts! (>= current-balance distribution-amount) err-insufficient-funds)
    
    ;; Update contributor earned amount
    (map-set contributors
      { project-id: project-id, contributor: contributor }
      (merge contributor-data {
        total-earned: (+ (get total-earned contributor-data) distribution-amount)
      })
    )
    
    ;; Update project balance
    (map-set project-balances
      { project-id: project-id }
      { balance: (- current-balance distribution-amount) }
    )
    
    (ok distribution-amount)
  )
)

;; Contributor claims their earned royalties
(define-public (claim-royalties (project-id uint))
  (let
    (
      (contributor-data (unwrap! (get-contributor project-id tx-sender) err-not-found))
      (claimable (- (get total-earned contributor-data) (get total-claimed contributor-data)))
    )
    (asserts! (> claimable u0) err-invalid-amount)
    
    ;; Transfer royalties to contributor
    (try! (as-contract (stx-transfer? claimable tx-sender tx-sender)))
    
    ;; Update claimed amount
    (map-set contributors
      { project-id: project-id, contributor: tx-sender }
      (merge contributor-data {
        total-claimed: (+ (get total-claimed contributor-data) claimable)
      })
    )
    
    (ok claimable)
  )
)

;; Toggle project active status
(define-public (toggle-project-status (project-id uint))
  (let
    (
      (project (unwrap! (get-project project-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner project)) err-unauthorized)
    
    (map-set projects
      { project-id: project-id }
      (merge project {
        is-active: (not (get is-active project))
      })
    )
    (ok (not (get is-active project)))
  )
)

;; Update platform fee (owner only)
(define-public (set-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u20) err-invalid-percentage) ;; Max 20% fee
    (var-set platform-fee-percentage new-fee)
    (ok true)
  )
)

;; Withdraw platform fees (owner only)
(define-public (withdraw-platform-fees (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (try! (as-contract (stx-transfer? amount tx-sender contract-owner)))
    (ok amount)
  )
)