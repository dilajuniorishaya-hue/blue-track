;; BlueTrack - Ocean Plastic Tracker Smart Contract
;; Verification system for ocean plastic waste collection efforts

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-registered (err u101))
(define-constant err-already-registered (err u102))
(define-constant err-invalid-weight (err u103))
(define-constant err-invalid-coordinates (err u104))
(define-constant err-event-not-found (err u105))
(define-constant err-already-validated (err u106))
(define-constant err-cannot-validate-own (err u107))
(define-constant err-collector-not-verified (err u108))
(define-constant err-invalid-event-id (err u109))
(define-constant err-validation-limit-reached (err u110))

;; Validation thresholds
(define-constant min-validations-required u3)
(define-constant max-validations-per-event u10)
(define-constant reputation-per-kg u10)
(define-constant reputation-per-validation u5)

;; Data Variables
(define-data-var total-plastic-collected uint u0)
(define-data-var total-events uint u0)
(define-data-var total-collectors uint u0)
(define-data-var next-event-id uint u1)

;; Data Maps

;; Collector Information
(define-map collectors
  principal
  {
    name: (string-ascii 50),
    total-collected: uint,
    events-count: uint,
    reputation-score: uint,
    verified: bool,
    registered-at: uint
  }
)

;; Collection Events
(define-map collection-events
  uint
  {
    collector: principal,
    latitude: int,
    longitude: int,
    weight-kg: uint,
    timestamp: uint,
    validated: bool,
    validation-count: uint,
    description: (string-utf8 200)
  }
)

;; Event Validations Tracking
(define-map event-validations
  { event-id: uint, validator: principal }
  { validated-at: uint, comments: (string-utf8 100) }
)

;; Collector Statistics by Region
(define-map regional-stats
  { lat-zone: int, lon-zone: int }
  { total-weight: uint, event-count: uint }
)

;; Private Functions

;; Calculate regional zone from coordinates (groups nearby locations)
(define-private (get-lat-zone (latitude int))
  (/ latitude 1000)
)

(define-private (get-lon-zone (longitude int))
  (/ longitude 1000)
)

;; Update regional statistics
(define-private (update-regional-stats (latitude int) (longitude int) (weight uint))
  (let
    (
      (lat-zone (get-lat-zone latitude))
      (lon-zone (get-lon-zone longitude))
      (region-key { lat-zone: lat-zone, lon-zone: lon-zone })
      (current-stats (default-to 
        { total-weight: u0, event-count: u0 }
        (map-get? regional-stats region-key)
      ))
    )
    (map-set regional-stats
      region-key
      {
        total-weight: (+ (get total-weight current-stats) weight),
        event-count: (+ (get event-count current-stats) u1)
      }
    )
  )
)

;; Calculate reputation score for a collector
(define-private (calculate-reputation (total-collected uint) (events-count uint) (validation-count uint))
  (+ 
    (* total-collected reputation-per-kg)
    (* validation-count reputation-per-validation)
    (* events-count u20)
  )
)

;; Validate coordinate ranges (simplified range check)
(define-private (valid-latitude (lat int))
  (and (>= lat -90000) (<= lat 90000))
)

(define-private (valid-longitude (lon int))
  (and (>= lon -180000) (<= lon 180000))
)

;; Public Functions

;; Register as a collector
(define-public (register-collector (name (string-ascii 50)))
  (let
    (
      (caller tx-sender)
    )
    (asserts! (is-none (map-get? collectors caller)) err-already-registered)
    (map-set collectors
      caller
      {
        name: name,
        total-collected: u0,
        events-count: u0,
        reputation-score: u0,
        verified: false,
        registered-at: stacks-block-height
      }
    )
    (var-set total-collectors (+ (var-get total-collectors) u1))
    (ok true)
  )
)

;; Log a collection event
(define-public (log-collection-event 
  (latitude int) 
  (longitude int) 
  (weight-kg uint)
  (description (string-utf8 200))
)
  (let
    (
      (caller tx-sender)
      (collector-data (unwrap! (map-get? collectors caller) err-not-registered))
      (event-id (var-get next-event-id))
    )
    ;; Validations
    (asserts! (> weight-kg u0) err-invalid-weight)
    (asserts! (valid-latitude latitude) err-invalid-coordinates)
    (asserts! (valid-longitude longitude) err-invalid-coordinates)
    
    ;; Create collection event
    (map-set collection-events
      event-id
      {
        collector: caller,
        latitude: latitude,
        longitude: longitude,
        weight-kg: weight-kg,
        timestamp: stacks-block-height,
        validated: false,
        validation-count: u0,
        description: description
      }
    )
    
    ;; Update collector statistics
    (map-set collectors
      caller
      (merge collector-data {
        total-collected: (+ (get total-collected collector-data) weight-kg),
        events-count: (+ (get events-count collector-data) u1),
        reputation-score: (calculate-reputation 
          (+ (get total-collected collector-data) weight-kg)
          (+ (get events-count collector-data) u1)
          u0
        )
      })
    )
    
    ;; Update global statistics
    (var-set total-plastic-collected (+ (var-get total-plastic-collected) weight-kg))
    (var-set total-events (+ (var-get total-events) u1))
    (var-set next-event-id (+ event-id u1))
    
    ;; Update regional statistics
    (update-regional-stats latitude longitude weight-kg)
    
    (ok event-id)
  )
)

;; Validate a collection event
(define-public (validate-event (event-id uint) (comments (string-utf8 100)))
  (let
    (
      (caller tx-sender)
      (validator-data (unwrap! (map-get? collectors caller) err-not-registered))
      (event-data (unwrap! (map-get? collection-events event-id) err-event-not-found))
      (validation-key { event-id: event-id, validator: caller })
      (event-collector (get collector event-data))
      (current-validations (get validation-count event-data))
    )
    ;; Validations
    (asserts! (not (is-eq caller event-collector)) err-cannot-validate-own)
    (asserts! (is-none (map-get? event-validations validation-key)) err-already-validated)
    (asserts! (< current-validations max-validations-per-event) err-validation-limit-reached)
    (asserts! (get verified validator-data) err-collector-not-verified)
    
    ;; Record validation
    (map-set event-validations
      validation-key
      {
        validated-at: stacks-block-height,
        comments: comments
      }
    )
    
    ;; Update event validation count
    (let
      (
        (new-validation-count (+ current-validations u1))
        (newly-validated (>= new-validation-count min-validations-required))
      )
      (map-set collection-events
        event-id
        (merge event-data {
          validation-count: new-validation-count,
          validated: newly-validated
        })
      )
      
      ;; Update validator reputation
      (map-set collectors
        caller
        (merge validator-data {
          reputation-score: (+ (get reputation-score validator-data) reputation-per-validation)
        })
      )
      
      (ok newly-validated)
    )
  )
)

;; Update collector verification status (admin only)
(define-public (update-collector-status (collector principal) (verified bool))
  (let
    (
      (collector-data (unwrap! (map-get? collectors collector) err-not-registered))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set collectors
      collector
      (merge collector-data { verified: verified })
    )
    (ok true)
  )
)

;; Batch register multiple collectors (admin only)
(define-public (batch-verify-collectors (collectors-list (list 20 principal)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map verify-collector-helper collectors-list))
  )
)

(define-private (verify-collector-helper (collector principal))
  (match (map-get? collectors collector)
    collector-data
      (begin
        (map-set collectors
          collector
          (merge collector-data { verified: true })
        )
        true
      )
    false
  )
)

;; Read-Only Functions

;; Get collector information
(define-read-only (get-collector (collector principal))
  (ok (map-get? collectors collector))
)

;; Get collection event details
(define-read-only (get-collection-event (event-id uint))
  (ok (map-get? collection-events event-id))
)

;; Get total plastic collected system-wide
(define-read-only (get-total-plastic-collected)
  (ok (var-get total-plastic-collected))
)

;; Get total number of events
(define-read-only (get-total-events)
  (ok (var-get total-events))
)

;; Get total number of registered collectors
(define-read-only (get-total-collectors)
  (ok (var-get total-collectors))
)

;; Get collector reputation score
(define-read-only (get-collector-reputation (collector principal))
  (match (map-get? collectors collector)
    collector-data (ok (get reputation-score collector-data))
    err-not-registered
  )
)

;; Check if a validator has validated a specific event
(define-read-only (has-validated-event (event-id uint) (validator principal))
  (ok (is-some (map-get? event-validations { event-id: event-id, validator: validator })))
)

;; Get validation count for an event
(define-read-only (get-event-validation-count (event-id uint))
  (match (map-get? collection-events event-id)
    event-data (ok (get validation-count event-data))
    err-event-not-found
  )
)

;; Get regional statistics
(define-read-only (get-regional-stats (latitude int) (longitude int))
  (let
    (
      (lat-zone (get-lat-zone latitude))
      (lon-zone (get-lon-zone longitude))
    )
    (ok (map-get? regional-stats { lat-zone: lat-zone, lon-zone: lon-zone }))
  )
)

;; Check if collector is verified
(define-read-only (is-collector-verified (collector principal))
  (match (map-get? collectors collector)
    collector-data (ok (get verified collector-data))
    err-not-registered
  )
)

;; Get event validation details
(define-read-only (get-validation-details (event-id uint) (validator principal))
  (ok (map-get? event-validations { event-id: event-id, validator: validator }))
)

;; Get collector's total events count
(define-read-only (get-collector-events-count (collector principal))
  (match (map-get? collectors collector)
    collector-data (ok (get events-count collector-data))
    err-not-registered
  )
)

;; Get collector's total collected weight
(define-read-only (get-collector-total-collected (collector principal))
  (match (map-get? collectors collector)
    collector-data (ok (get total-collected collector-data))
    err-not-registered
  )
)

;; Check if event is validated
(define-read-only (is-event-validated (event-id uint))
  (match (map-get? collection-events event-id)
    event-data (ok (get validated event-data))
    err-event-not-found
  )
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (ok contract-owner)
)

;; Get next event ID
(define-read-only (get-next-event-id)
  (ok (var-get next-event-id))
)

;; Get minimum validations required
(define-read-only (get-min-validations-required)
  (ok min-validations-required)
)

;; Get reputation calculation parameters
(define-read-only (get-reputation-parameters)
  (ok {
    reputation-per-kg: reputation-per-kg,
    reputation-per-validation: reputation-per-validation,
    min-validations: min-validations-required
  })
)

;; title: ocean-plastic-tracker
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

