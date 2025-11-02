;; title: royalty-splitter
;; version: 1.0.0
;; summary: Automated music streaming royalty calculation and distribution
;; description: Track music plays, calculate royalties per play, split payments among stakeholders, and distribute funds automatically

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-invalid-percentage (err u104))
(define-constant err-already-exists (err u105))
(define-constant err-insufficient-balance (err u106))
(define-constant err-invalid-split (err u107))
(define-constant err-max-stakeholders (err u108))
(define-constant err-track-inactive (err u109))
(define-constant err-no-earnings (err u110))

;; Track status constants
(define-constant status-active u1)
(define-constant status-inactive u2)
(define-constant status-suspended u3)

;; Maximum stakeholders per track
(define-constant max-stakeholders u10)

;; Basis points for percentage calculations (100% = 10000)
(define-constant basis-points-total u10000)

;; Data Variables
(define-data-var track-nonce uint u0)
(define-data-var total-plays uint u0)
(define-data-var total-royalties-distributed uint u0)

;; Data Maps

;; Track information
(define-map tracks
  uint
  {
    creator: principal,
    title: (string-ascii 100),
    artist: (string-ascii 100),
    per-play-rate: uint,
    total-plays: uint,
    total-earned: uint,
    status: uint,
    created-at: uint
  }
)

;; Rights holders/stakeholders for each track
(define-map track-stakeholders
  { track-id: uint, stakeholder: principal }
  {
    percentage: uint,
    role: (string-ascii 50),
    total-earned: uint,
    withdrawn: uint
  }
)

;; Stakeholder count per track
(define-map track-stakeholder-count
  uint
  { count: uint }
)

;; Play records
(define-map plays
  { track-id: uint, play-id: uint }
  {
    played-at: uint,
    platform: (string-ascii 50),
    royalty-amount: uint
  }
)

;; Play count per track
(define-map track-play-count
  uint
  { count: uint }
)

;; Pending withdrawals
(define-map pending-earnings
  { track-id: uint, stakeholder: principal }
  { amount: uint }
)

;; Private Functions

(define-private (get-stakeholder-count (track-id uint))
  (default-to u0 (get count (map-get? track-stakeholder-count track-id)))
)

(define-private (increment-stakeholder-count (track-id uint))
  (let
    (
      (current-count (get-stakeholder-count track-id))
    )
    (map-set track-stakeholder-count track-id { count: (+ current-count u1) })
  )
)

(define-private (get-play-count (track-id uint))
  (default-to u0 (get count (map-get? track-play-count track-id)))
)

(define-private (calculate-stakeholder-share (amount uint) (percentage uint))
  (/ (* amount percentage) basis-points-total)
)

;; Public Functions

;; Register a new track with initial stakeholder
(define-public (register-track
    (title (string-ascii 100))
    (artist (string-ascii 100))
    (per-play-rate uint)
  )
  (let
    (
      (track-id (+ (var-get track-nonce) u1))
    )
    (asserts! (> per-play-rate u0) err-invalid-amount)
    
    (map-set tracks track-id
      {
        creator: tx-sender,
        title: title,
        artist: artist,
        per-play-rate: per-play-rate,
        total-plays: u0,
        total-earned: u0,
        status: status-active,
        created-at: stacks-block-height
      }
    )
    
    (map-set track-stakeholder-count track-id { count: u0 })
    (map-set track-play-count track-id { count: u0 })
    (var-set track-nonce track-id)
    
    (ok track-id)
  )
)

;; Add a stakeholder to a track
(define-public (add-stakeholder
    (track-id uint)
    (stakeholder principal)
    (percentage uint)
    (role (string-ascii 50))
  )
  (let
    (
      (track (unwrap! (map-get? tracks track-id) err-not-found))
      (stakeholder-count (get-stakeholder-count track-id))
    )
    (asserts! (is-eq tx-sender (get creator track)) err-unauthorized)
    (asserts! (< stakeholder-count max-stakeholders) err-max-stakeholders)
    (asserts! (and (> percentage u0) (<= percentage basis-points-total)) err-invalid-percentage)
    (asserts! (is-none (map-get? track-stakeholders { track-id: track-id, stakeholder: stakeholder })) err-already-exists)
    
    (map-set track-stakeholders
      { track-id: track-id, stakeholder: stakeholder }
      {
        percentage: percentage,
        role: role,
        total-earned: u0,
        withdrawn: u0
      }
    )
    
    (increment-stakeholder-count track-id)
    
    (ok true)
  )
)

;; Update stakeholder percentage (requires creator authorization)
(define-public (update-stakeholder-percentage
    (track-id uint)
    (stakeholder principal)
    (new-percentage uint)
  )
  (let
    (
      (track (unwrap! (map-get? tracks track-id) err-not-found))
      (stakeholder-data (unwrap! (map-get? track-stakeholders
        { track-id: track-id, stakeholder: stakeholder }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get creator track)) err-unauthorized)
    (asserts! (and (> new-percentage u0) (<= new-percentage basis-points-total)) err-invalid-percentage)
    
    (ok (map-set track-stakeholders
      { track-id: track-id, stakeholder: stakeholder }
      (merge stakeholder-data { percentage: new-percentage })
    ))
  )
)

;; Record a play and distribute royalties
(define-public (record-play
    (track-id uint)
    (platform (string-ascii 50))
  )
  (let
    (
      (track (unwrap! (map-get? tracks track-id) err-not-found))
      (per-play-rate (get per-play-rate track))
      (play-count (get-play-count track-id))
      (new-play-id (+ play-count u1))
    )
    (asserts! (is-eq (get status track) status-active) err-track-inactive)
    
    ;; Record the play
    (map-set plays
      { track-id: track-id, play-id: new-play-id }
      {
        played-at: stacks-block-height,
        platform: platform,
        royalty-amount: per-play-rate
      }
    )
    
    ;; Update play counts
    (map-set track-play-count track-id { count: new-play-id })
    (var-set total-plays (+ (var-get total-plays) u1))
    
    ;; Update track totals
    (map-set tracks track-id
      (merge track {
        total-plays: (+ (get total-plays track) u1),
        total-earned: (+ (get total-earned track) per-play-rate)
      })
    )
    
    (ok new-play-id)
  )
)

;; Distribute accumulated royalties to a stakeholder
(define-public (distribute-royalties (track-id uint) (stakeholder principal))
  (let
    (
      (track (unwrap! (map-get? tracks track-id) err-not-found))
      (stakeholder-data (unwrap! (map-get? track-stakeholders
        { track-id: track-id, stakeholder: stakeholder }) err-not-found))
      (track-total-earned (get total-earned track))
      (stakeholder-percentage (get percentage stakeholder-data))
      (stakeholder-total-share (calculate-stakeholder-share track-total-earned stakeholder-percentage))
      (already-withdrawn (get withdrawn stakeholder-data))
      (pending-amount (- stakeholder-total-share already-withdrawn))
    )
    (asserts! (> pending-amount u0) err-no-earnings)
    
    ;; Transfer royalties
    (try! (as-contract (stx-transfer? pending-amount tx-sender stakeholder)))
    
    ;; Update stakeholder records
    (map-set track-stakeholders
      { track-id: track-id, stakeholder: stakeholder }
      (merge stakeholder-data {
        total-earned: stakeholder-total-share,
        withdrawn: stakeholder-total-share
      })
    )
    
    ;; Update global stats
    (var-set total-royalties-distributed (+ (var-get total-royalties-distributed) pending-amount))
    
    (ok pending-amount)
  )
)

;; Batch record multiple plays
(define-public (batch-record-plays
    (track-id uint)
    (play-count uint)
    (platform (string-ascii 50))
  )
  (let
    (
      (track (unwrap! (map-get? tracks track-id) err-not-found))
      (per-play-rate (get per-play-rate track))
      (total-royalty (* play-count per-play-rate))
      (current-plays (get total-plays track))
    )
    (asserts! (is-eq (get status track) status-active) err-track-inactive)
    (asserts! (> play-count u0) err-invalid-amount)
    
    ;; Update track totals
    (map-set tracks track-id
      (merge track {
        total-plays: (+ current-plays play-count),
        total-earned: (+ (get total-earned track) total-royalty)
      })
    )
    
    ;; Update global plays
    (var-set total-plays (+ (var-get total-plays) play-count))
    
    (ok play-count)
  )
)

;; Deposit funds to contract for royalty payments
(define-public (deposit-royalty-funds (amount uint))
  (begin
    (asserts! (> amount u0) err-invalid-amount)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (ok amount)
  )
)

;; Withdraw earnings (stakeholder can claim their share)
(define-public (withdraw-earnings (track-id uint))
  (distribute-royalties track-id tx-sender)
)

;; Update track status (creator only)
(define-public (update-track-status (track-id uint) (new-status uint))
  (let
    (
      (track (unwrap! (map-get? tracks track-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get creator track)) err-unauthorized)
    (asserts! (or (is-eq new-status status-active)
                  (or (is-eq new-status status-inactive)
                      (is-eq new-status status-suspended))) err-invalid-amount)
    
    (ok (map-set tracks track-id
      (merge track { status: new-status })
    ))
  )
)

;; Read-Only Functions

(define-read-only (get-track (track-id uint))
  (map-get? tracks track-id)
)

(define-read-only (get-stakeholder
    (track-id uint)
    (stakeholder principal)
  )
  (map-get? track-stakeholders { track-id: track-id, stakeholder: stakeholder })
)

(define-read-only (get-play
    (track-id uint)
    (play-id uint)
  )
  (map-get? plays { track-id: track-id, play-id: play-id })
)

(define-read-only (get-pending-earnings
    (track-id uint)
    (stakeholder principal)
  )
  (match (map-get? tracks track-id)
    track
      (match (map-get? track-stakeholders { track-id: track-id, stakeholder: stakeholder })
        stakeholder-data
          (let
            (
              (track-total-earned (get total-earned track))
              (stakeholder-percentage (get percentage stakeholder-data))
              (stakeholder-total-share (calculate-stakeholder-share track-total-earned stakeholder-percentage))
              (already-withdrawn (get withdrawn stakeholder-data))
            )
            (ok (- stakeholder-total-share already-withdrawn))
          )
        err-not-found
      )
    err-not-found
  )
)

(define-read-only (get-track-count)
  (var-get track-nonce)
)

(define-read-only (get-total-plays)
  (var-get total-plays)
)

(define-read-only (get-total-royalties-distributed)
  (var-get total-royalties-distributed)
)

(define-read-only (get-track-statistics (track-id uint))
  (match (map-get? tracks track-id)
    track
      (ok {
        total-plays: (get total-plays track),
        total-earned: (get total-earned track),
        per-play-rate: (get per-play-rate track),
        stakeholder-count: (get-stakeholder-count track-id),
        status: (get status track)
      })
    err-not-found
  )
)

(define-read-only (calculate-earnings-preview
    (track-id uint)
    (stakeholder principal)
  )
  (match (map-get? tracks track-id)
    track
      (match (map-get? track-stakeholders { track-id: track-id, stakeholder: stakeholder })
        stakeholder-data
          (let
            (
              (track-total-earned (get total-earned track))
              (percentage (get percentage stakeholder-data))
              (total-share (calculate-stakeholder-share track-total-earned percentage))
              (already-withdrawn (get withdrawn stakeholder-data))
              (pending (- total-share already-withdrawn))
            )
            (ok {
              total-share: total-share,
              withdrawn: already-withdrawn,
              pending: pending,
              percentage: percentage
            })
          )
        err-not-found
      )
    err-not-found
  )
)

