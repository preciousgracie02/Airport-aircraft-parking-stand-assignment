;; Stand Assignment Coordinator Contract
;; Manages airport parking stand allocation, ground equipment coordination, and turnaround optimization

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-stand-occupied (err u104))
(define-constant err-invalid-input (err u105))
(define-constant err-conflict (err u106))

;; Assignment status codes
(define-constant status-scheduled u1)
(define-constant status-aircraft-taxiing u2)
(define-constant status-on-stand u3)
(define-constant status-servicing u4)
(define-constant status-boarding u5)
(define-constant status-pushback u6)
(define-constant status-completed u7)
(define-constant status-cancelled u8)

;; Stand types
(define-constant stand-type-contact u1)
(define-constant stand-type-remote u2)
(define-constant stand-type-hardstand u3)

;; Data Variables
(define-data-var assignment-counter uint u0)
(define-data-var stand-counter uint u0)
(define-data-var total-assignments uint u0)
(define-data-var total-conflicts uint u0)

;; Data Maps
(define-map parking-stands
  uint
  {
    stand-number: (string-ascii 20),
    stand-type: uint,
    terminal: (string-ascii 10),
    max-wingspan: uint,
    max-length: uint,
    jet-bridges: uint,
    is-available: bool,
    registered-by: principal,
    registered-at: uint
  }
)

(define-map stand-assignments
  uint
  {
    stand-id: uint,
    flight-number: (string-ascii 20),
    aircraft-type: (string-ascii 20),
    airline: (string-ascii 50),
    scheduled-arrival: uint,
    scheduled-departure: uint,
    actual-arrival: uint,
    status: uint,
    assigned-by: principal,
    assigned-at: uint,
    updated-at: uint
  }
)

(define-map equipment-requirements
  uint
  {
    assignment-id: uint,
    gpu-required: bool,
    asu-required: bool,
    catering-required: bool,
    fuel-required: bool,
    lavatory-service: bool,
    water-service: bool,
    equipment-notes: (string-utf8 200)
  }
)

(define-map conflict-log
  uint
  {
    stand-id: uint,
    conflicting-assignments: (list 5 uint),
    resolved: bool,
    resolution-notes: (string-utf8 300),
    reported-at: uint,
    resolved-at: uint
  }
)

(define-map operator-registry
  principal
  {
    name: (string-ascii 100),
    role: (string-ascii 50),
    active: bool,
    registered-at: uint
  }
)

(define-map stand-utilization
  uint
  uint
)

(define-map airline-assignments
  (string-ascii 50)
  uint
)

;; Private Functions
(define-private (is-valid-status (status uint))
  (or
    (is-eq status status-scheduled)
    (is-eq status status-aircraft-taxiing)
    (is-eq status status-on-stand)
    (is-eq status status-servicing)
    (is-eq status status-boarding)
    (is-eq status status-pushback)
    (is-eq status status-completed)
    (is-eq status status-cancelled)
  )
)

(define-private (is-valid-stand-type (stand-type uint))
  (or
    (is-eq stand-type stand-type-contact)
    (is-eq stand-type stand-type-remote)
    (is-eq stand-type stand-type-hardstand)
  )
)

(define-private (is-operator (account principal))
  (match (map-get? operator-registry account)
    registry (get active registry)
    false
  )
)

;; Public Functions

;; Register airport operations staff
(define-public (register-operator (name (string-ascii 100)) (role (string-ascii 50)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set operator-registry tx-sender {
      name: name,
      role: role,
      active: true,
      registered-at: block-height
    }))
  )
)

;; Register a parking stand
(define-public (register-stand
  (stand-number (string-ascii 20))
  (stand-type uint)
  (terminal (string-ascii 10))
  (max-wingspan uint)
  (max-length uint)
  (jet-bridges uint)
)
  (let
    (
      (stand-id (+ (var-get stand-counter) u1))
    )
    (asserts! (is-operator tx-sender) err-unauthorized)
    (asserts! (is-valid-stand-type stand-type) err-invalid-input)
    
    (map-set parking-stands stand-id {
      stand-number: stand-number,
      stand-type: stand-type,
      terminal: terminal,
      max-wingspan: max-wingspan,
      max-length: max-length,
      jet-bridges: jet-bridges,
      is-available: true,
      registered-by: tx-sender,
      registered-at: block-height
    })
    
    (var-set stand-counter stand-id)
    (ok stand-id)
  )
)

;; Create stand assignment
(define-public (create-assignment
  (stand-id uint)
  (flight-number (string-ascii 20))
  (aircraft-type (string-ascii 20))
  (airline (string-ascii 50))
  (scheduled-arrival uint)
  (scheduled-departure uint)
)
  (let
    (
      (assignment-id (+ (var-get assignment-counter) u1))
      (stand (unwrap! (map-get? parking-stands stand-id) err-not-found))
    )
    (asserts! (is-operator tx-sender) err-unauthorized)
    (asserts! (get is-available stand) err-stand-occupied)
    
    (map-set stand-assignments assignment-id {
      stand-id: stand-id,
      flight-number: flight-number,
      aircraft-type: aircraft-type,
      airline: airline,
      scheduled-arrival: scheduled-arrival,
      scheduled-departure: scheduled-departure,
      actual-arrival: u0,
      status: status-scheduled,
      assigned-by: tx-sender,
      assigned-at: block-height,
      updated-at: block-height
    })
    
    ;; Update stand availability
    (map-set parking-stands stand-id
      (merge stand { is-available: false })
    )
    
    (var-set assignment-counter assignment-id)
    (var-set total-assignments (+ (var-get total-assignments) u1))
    
    ;; Update utilization
    (map-set stand-utilization stand-id
      (+ (default-to u0 (map-get? stand-utilization stand-id)) u1)
    )
    
    ;; Update airline statistics
    (map-set airline-assignments airline
      (+ (default-to u0 (map-get? airline-assignments airline)) u1)
    )
    
    (ok assignment-id)
  )
)

;; Update assignment status
(define-public (update-assignment-status
  (assignment-id uint)
  (new-status uint)
  (actual-arrival uint)
)
  (let
    (
      (assignment (unwrap! (map-get? stand-assignments assignment-id) err-not-found))
    )
    (asserts! (is-operator tx-sender) err-unauthorized)
    (asserts! (is-valid-status new-status) err-invalid-status)
    
    (map-set stand-assignments assignment-id
      (merge assignment {
        status: new-status,
        actual-arrival: actual-arrival,
        updated-at: block-height
      })
    )
    
    ;; If completed or cancelled, release the stand
    (if (or (is-eq new-status status-completed) (is-eq new-status status-cancelled))
      (match (map-get? parking-stands (get stand-id assignment))
        stand (map-set parking-stands (get stand-id assignment)
                (merge stand { is-available: true }))
        false
      )
      true
    )
    
    (ok true)
  )
)

;; Coordinate ground equipment
(define-public (coordinate-equipment
  (assignment-id uint)
  (gpu-required bool)
  (asu-required bool)
  (catering-required bool)
  (fuel-required bool)
  (lavatory-service bool)
  (water-service bool)
  (equipment-notes (string-utf8 200))
)
  (let
    (
      (assignment (unwrap! (map-get? stand-assignments assignment-id) err-not-found))
    )
    (asserts! (is-operator tx-sender) err-unauthorized)
    
    (ok (map-set equipment-requirements assignment-id {
      assignment-id: assignment-id,
      gpu-required: gpu-required,
      asu-required: asu-required,
      catering-required: catering-required,
      fuel-required: fuel-required,
      lavatory-service: lavatory-service,
      water-service: water-service,
      equipment-notes: equipment-notes
    }))
  )
)

;; Report and log conflicts
(define-public (report-conflict
  (stand-id uint)
  (conflicting-assignments (list 5 uint))
  (resolution-notes (string-utf8 300))
)
  (let
    (
      (conflict-id (+ (var-get total-conflicts) u1))
    )
    (asserts! (is-operator tx-sender) err-unauthorized)
    
    (map-set conflict-log conflict-id {
      stand-id: stand-id,
      conflicting-assignments: conflicting-assignments,
      resolved: false,
      resolution-notes: resolution-notes,
      reported-at: block-height,
      resolved-at: u0
    })
    
    (var-set total-conflicts conflict-id)
    (ok conflict-id)
  )
)

;; Resolve conflict
(define-public (resolve-conflict (conflict-id uint) (resolution-notes (string-utf8 300)))
  (let
    (
      (conflict (unwrap! (map-get? conflict-log conflict-id) err-not-found))
    )
    (asserts! (is-operator tx-sender) err-unauthorized)
    
    (ok (map-set conflict-log conflict-id
      (merge conflict {
        resolved: true,
        resolution-notes: resolution-notes,
        resolved-at: block-height
      })
    ))
  )
)

;; Deactivate operator
(define-public (deactivate-operator (operator principal))
  (let
    (
      (registry (unwrap! (map-get? operator-registry operator) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set operator-registry operator
      (merge registry { active: false })
    ))
  )
)

;; Read-only Functions

(define-read-only (get-stand (stand-id uint))
  (ok (map-get? parking-stands stand-id))
)

(define-read-only (get-assignment (assignment-id uint))
  (ok (map-get? stand-assignments assignment-id))
)

(define-read-only (get-equipment-requirements (assignment-id uint))
  (ok (map-get? equipment-requirements assignment-id))
)

(define-read-only (get-conflict (conflict-id uint))
  (ok (map-get? conflict-log conflict-id))
)

(define-read-only (get-operator-info (operator principal))
  (ok (map-get? operator-registry operator))
)

(define-read-only (get-stand-utilization (stand-id uint))
  (ok (default-to u0 (map-get? stand-utilization stand-id)))
)

(define-read-only (get-airline-stats (airline (string-ascii 50)))
  (ok (default-to u0 (map-get? airline-assignments airline)))
)

(define-read-only (get-statistics)
  (ok {
    total-assignments: (var-get total-assignments),
    total-conflicts: (var-get total-conflicts),
    total-stands: (var-get stand-counter),
    current-assignment-counter: (var-get assignment-counter)
  })
)

(define-read-only (get-contract-owner)
  (ok contract-owner)
)


;; title: stand-assignment-coordinator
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

