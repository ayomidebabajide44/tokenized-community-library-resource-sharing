;; Resource Sharing Contract
;; Manages lending, borrowing, and cataloging of resources in a community library network

;; Constants and errors
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-unavailable (err u203))
(define-constant err-invalid (err u204))
(define-constant err-unauthorized (err u205))
(define-constant err-overdue (err u206))

;; Data Vars
(define-data-var next-resource-id uint u1)
(define-data-var next-loan-id uint u1)
(define-data-var total-resources uint u0)
(define-data-var total-loans uint u0)
(define-data-var max-loan-duration uint u14400) ;; blocks (~100 hours)
(define-data-var penalty-rate uint u1000) ;; in micro tokens per block overdue (abstract)

;; Data Maps
(define-map resources
    uint
    {
        title: (string-ascii 120),
        author: (string-ascii 80),
        category: (string-ascii 50),
        format: (string-ascii 20),
        uri: (optional (string-utf8 256)),
        owner: principal,
        available: bool,
        added-date: uint,
        last-updated: uint,
        total-borrows: uint
    }
)

(define-map loans
    uint
    {
        resource-id: uint,
        borrower: principal,
        start-block: uint,
        due-block: uint,
        return-block: (optional uint),
        status: (string-ascii 20),
        penalty-accrued: uint
    }
)

(define-map resource-owners
    principal
    (list 100 uint)
)

(define-map borrower-history
    principal
    (list 100 uint)
)

(define-map resource-ratings
    { resource-id: uint, rater: principal }
    {
        score: uint,
        comment: (optional (string-ascii 140)),
        rated-block: uint
    }
)

(define-map resource-tags
    { resource-id: uint, tag: (string-ascii 30) }
    bool
)

(define-map resource-search-index
    (string-ascii 50)
    (list 200 uint)
)

;; Private Helpers
(define-private (is-owner)
    (is-eq tx-sender contract-owner)
)

(define-private (min (a uint) (b uint))
    (if (< a b) a b)
)

(define-private (now)
    burn-block-height
)

(define-private (generate-resource-id)
    (let (
        (id (var-get next-resource-id))
    )
        (var-set next-resource-id (+ id u1))
        id
    )
)

(define-private (generate-loan-id)
    (let (
        (id (var-get next-loan-id))
    )
        (var-set next-loan-id (+ id u1))
        id
    )
)

(define-private (append-safe-100 (lst (list 100 uint)) (item uint))
    (unwrap-panic (as-max-len? (append lst item) u100))
)

(define-private (append-safe-200 (lst (list 200 uint)) (item uint))
    (unwrap-panic (as-max-len? (append lst item) u200))
)

(define-private (index-resource (resource-id uint) (category (string-ascii 50)))
    (let (
        (current (default-to (list) (map-get? resource-search-index category)))
    )
        (map-set resource-search-index category (append-safe-200 current resource-id))
        true
    )
)

;; Public Functions

;; Add a resource to the catalog
(define-public (add-resource (title (string-ascii 120)) (author (string-ascii 80)) (category (string-ascii 50)) (format (string-ascii 20)) (uri (optional (string-utf8 256))))
    (let (
        (resource-id (generate-resource-id))
        (record {
            title: title,
            author: author,
            category: category,
            format: format,
            uri: uri,
            owner: tx-sender,
            available: true,
            added-date: (now),
            last-updated: (now),
            total-borrows: u0
        })
        (owned (default-to (list) (map-get? resource-owners tx-sender)))
    )
        (map-set resources resource-id record)
        (map-set resource-owners tx-sender (append-safe-100 owned resource-id))
        (index-resource resource-id category)
        (var-set total-resources (+ (var-get total-resources) u1))
        (ok resource-id)
    )
)

;; Update a resource
(define-public (update-resource (resource-id uint) (title (string-ascii 120)) (author (string-ascii 80)) (category (string-ascii 50)) (format (string-ascii 20)) (uri (optional (string-utf8 256))))
    (let (
        (record (unwrap! (map-get? resources resource-id) err-not-found))
        (updated (merge record {
            title: title,
            author: author,
            category: category,
            format: format,
            uri: uri,
            last-updated: (now)
        }))
    )
        (asserts! (is-eq (get owner record) tx-sender) err-unauthorized)
        (map-set resources resource-id updated)
        (ok true)
    )
)

;; Toggle availability
(define-public (set-availability (resource-id uint) (available bool))
    (let ((record (unwrap! (map-get? resources resource-id) err-not-found)))
        (asserts! (is-eq (get owner record) tx-sender) err-unauthorized)
        (map-set resources resource-id (merge record {available: available, last-updated: (now)}))
        (ok true)
    )
)

;; Borrow a resource
(define-public (borrow (resource-id uint) (duration uint))
    (let (
        (record (unwrap! (map-get? resources resource-id) err-not-found))
        (loan-id (generate-loan-id))
        (due (+ (now) (min duration (var-get max-loan-duration))))
        (loan {
            resource-id: resource-id,
            borrower: tx-sender,
            start-block: (now),
            due-block: due,
            return-block: none,
            status: "active",
            penalty-accrued: u0
        })
        (history (default-to (list) (map-get? borrower-history tx-sender)))
    )
        (asserts! (get available record) err-unavailable)
        (map-set resources resource-id (merge record { available: false, total-borrows: (+ (get total-borrows record) u1), last-updated: (now)}))
        (map-set loans loan-id loan)
        (map-set borrower-history tx-sender (append-safe-100 history loan-id))
        (var-set total-loans (+ (var-get total-loans) u1))
        (ok loan-id)
    )
)

;; Return a resource
(define-public (return (loan-id uint))
    (let (
        (loan (unwrap! (map-get? loans loan-id) err-not-found))
        (resource (unwrap! (map-get? resources (get resource-id loan)) err-not-found))
        (is-overdue (> (now) (get due-block loan)))
        (overdue-blocks (if is-overdue (- (now) (get due-block loan)) u0))
        (penalty (* (var-get penalty-rate) overdue-blocks))
    )
        (asserts! (is-eq (get borrower loan) tx-sender) err-unauthorized)
        (asserts! (is-eq (get status loan) "active") err-invalid)
        
        (map-set loans loan-id (merge loan { return-block: (some (now)), status: "returned", penalty-accrued: penalty }))
        (map-set resources (get resource-id loan) (merge resource { available: true, last-updated: (now)}))
        (ok {returned: true, overdue: is-overdue, penalty: penalty})
    )
)

;; Rate a resource
(define-public (rate (resource-id uint) (score uint) (comment (optional (string-ascii 140))))
    (let (
        (record (unwrap! (map-get? resources resource-id) err-not-found))
    )
        (asserts! (<= score u5) err-invalid)
        (map-set resource-ratings { resource-id: resource-id, rater: tx-sender } { score: score, comment: comment, rated-block: (now) })
        (ok true)
    )
)

;; Add a tag to a resource
(define-public (add-tag (resource-id uint) (tag-name (string-ascii 30)))
    (begin
        (asserts! (is-some (map-get? resources resource-id)) err-not-found)
        (map-set resource-tags { resource-id: resource-id, tag: tag-name } true)
        (ok true)
    )
)

;; Read-Only Functions

(define-read-only (get-resource (resource-id uint))
    (map-get? resources resource-id)
)

(define-read-only (get-loan (loan-id uint))
    (map-get? loans loan-id)
)

(define-read-only (get-resources-by-owner (owner principal))
    (default-to (list) (map-get? resource-owners owner))
)

(define-read-only (get-borrower-history (borrower principal))
    (default-to (list) (map-get? borrower-history borrower))
)

(define-read-only (get-rating (resource-id uint) (rater principal))
    (map-get? resource-ratings { resource-id: resource-id, rater: rater })
)

(define-read-only (is-tagged (resource-id uint) (tag (string-ascii 30)))
    (default-to false (map-get? resource-tags { resource-id: resource-id, tag: tag }))
)

(define-read-only (search-by-category (category (string-ascii 50)))
    (default-to (list) (map-get? resource-search-index category))
)

(define-read-only (get-stats)
    {
        total-resources: (var-get total-resources),
        total-loans: (var-get total-loans),
        next-resource-id: (var-get next-resource-id),
        next-loan-id: (var-get next-loan-id)
    }
)


;; title: resource-sharing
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

