;; Education Tracker Contract
;; Tracks continuing education and professional development requirements

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u500))
(define-constant ERR-PROFESSIONAL-NOT-FOUND (err u501))
(define-constant ERR-INVALID-INPUT (err u502))
(define-constant ERR-COURSE-NOT-FOUND (err u503))
(define-constant ERR-ALREADY-COMPLETED (err u504))
(define-constant ERR-INSUFFICIENT-CREDITS (err u505))

;; Data Variables
(define-data-var next-course-id uint u1)
(define-data-var next-completion-id uint u1)

;; Data Maps
(define-map education-requirements
  { professional-id: uint }
  {
    required-credits-annual: uint,
    current-credits: uint,
    compliance-status: (string-ascii 20),
    last-compliance-check: uint,
    next-deadline: uint
  }
)

(define-map approved-courses
  { course-id: uint }
  {
    course-name: (string-ascii 100),
    provider: (string-ascii 100),
    category: (string-ascii 50),
    credit-hours: uint,
    cost: uint,
    status: (string-ascii 20)
  }
)

(define-map course-completions
  { completion-id: uint }
  {
    professional-id: uint,
    course-id: uint,
    completion-date: uint,
    grade: (optional uint),
    certificate-hash: (optional (buff 32))
  }
)

(define-map professional-completions
  { professional-id: uint, completion-index: uint }
  { completion-id: uint }
)

(define-map professional-completion-count
  { professional-id: uint }
  { count: uint }
)

(define-map credit-categories
  { category: (string-ascii 50) }
  { multiplier: uint, max-credits: uint }
)

;; Initialize credit categories
(map-set credit-categories { category: "Ethics" } { multiplier: u150, max-credits: u10 })
(map-set credit-categories { category: "Technical Skills" } { multiplier: u100, max-credits: u20 })
(map-set credit-categories { category: "Industry Knowledge" } { multiplier: u100, max-credits: u15 })
(map-set credit-categories { category: "Leadership" } { multiplier: u75, max-credits: u8 })
(map-set credit-categories { category: "Regulatory Updates" } { multiplier: u125, max-credits: u12 })

;; Public Functions

;; Set education requirements for professional
(define-public (set-education-requirements
  (professional-id uint)
  (required-credits-annual uint))
  (let
    (
      (current-year-end (+ block-height u52560)) ;; Approximate blocks in a year
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> professional-id u0) ERR-PROFESSIONAL-NOT-FOUND)
    (asserts! (> required-credits-annual u0) ERR-INVALID-INPUT)

    (map-set education-requirements
      { professional-id: professional-id }
      {
        required-credits-annual: required-credits-annual,
        current-credits: u0,
        compliance-status: "pending",
        last-compliance-check: block-height,
        next-deadline: current-year-end
      }
    )
    (ok true)
  )
)

;; Add approved course
(define-public (add-approved-course
  (course-name (string-ascii 100))
  (provider (string-ascii 100))
  (category (string-ascii 50))
  (credit-hours uint)
  (cost uint))
  (let
    (
      (course-id (var-get next-course-id))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> (len course-name) u0) ERR-INVALID-INPUT)
    (asserts! (> (len provider) u0) ERR-INVALID-INPUT)
    (asserts! (> credit-hours u0) ERR-INVALID-INPUT)
    (asserts! (is-some (map-get? credit-categories { category: category })) ERR-INVALID-INPUT)

    (map-set approved-courses
      { course-id: course-id }
      {
        course-name: course-name,
        provider: provider,
        category: category,
        credit-hours: credit-hours,
        cost: cost,
        status: "active"
      }
    )

    (var-set next-course-id (+ course-id u1))
    (ok course-id)
  )
)

;; Record course completion
(define-public (record-course-completion
  (professional-id uint)
  (course-id uint)
  (grade (optional uint))
  (certificate-hash (optional (buff 32))))
  (let
    (
      (completion-id (var-get next-completion-id))
      (course (unwrap! (map-get? approved-courses { course-id: course-id }) ERR-COURSE-NOT-FOUND))
      (requirements (unwrap! (map-get? education-requirements { professional-id: professional-id }) ERR-PROFESSIONAL-NOT-FOUND))
      (category-info (unwrap-panic (map-get? credit-categories { category: (get category course) })))
      (effective-credits (calculate-effective-credits (get credit-hours course) (get multiplier category-info)))
      (current-count (default-to u0 (get count (map-get? professional-completion-count { professional-id: professional-id }))))
    )
    (asserts! (> professional-id u0) ERR-PROFESSIONAL-NOT-FOUND)
    (asserts! (is-eq (get status course) "active") ERR-COURSE-NOT-FOUND)

    ;; Validate grade if provided
    (match grade
      g (asserts! (<= g u100) ERR-INVALID-INPUT)
      true)

    (map-set course-completions
      { completion-id: completion-id }
      {
        professional-id: professional-id,
        course-id: course-id,
        completion-date: block-height,
        grade: grade,
        certificate-hash: certificate-hash
      }
    )

    (map-set professional-completions
      { professional-id: professional-id, completion-index: current-count }
      { completion-id: completion-id }
    )

    (map-set professional-completion-count
      { professional-id: professional-id }
      { count: (+ current-count u1) }
    )

    ;; Update professional's credit total
    (map-set education-requirements
      { professional-id: professional-id }
      (merge requirements { current-credits: (+ (get current-credits requirements) effective-credits) })
    )

    (var-set next-completion-id (+ completion-id u1))
    (ok completion-id)
  )
)

;; Check compliance status
(define-public (check-compliance (professional-id uint))
  (let
    (
      (requirements (unwrap! (map-get? education-requirements { professional-id: professional-id }) ERR-PROFESSIONAL-NOT-FOUND))
      (is-compliant (>= (get current-credits requirements) (get required-credits-annual requirements)))
      (new-status (if is-compliant "compliant" "non-compliant"))
    )
    (map-set education-requirements
      { professional-id: professional-id }
      (merge requirements {
        compliance-status: new-status,
        last-compliance-check: block-height
      })
    )
    (ok is-compliant)
  )
)

;; Reset annual credits (called at year end)
(define-public (reset-annual-credits (professional-id uint))
  (let
    (
      (requirements (unwrap! (map-get? education-requirements { professional-id: professional-id }) ERR-PROFESSIONAL-NOT-FOUND))
      (new-deadline (+ block-height u52560)) ;; Next year
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)

    (map-set education-requirements
      { professional-id: professional-id }
      (merge requirements {
        current-credits: u0,
        compliance-status: "pending",
        next-deadline: new-deadline,
        last-compliance-check: block-height
      })
    )
    (ok true)
  )
)

;; Read-only Functions

;; Get education requirements
(define-read-only (get-education-requirements (professional-id uint))
  (map-get? education-requirements { professional-id: professional-id })
)

;; Get approved course
(define-read-only (get-approved-course (course-id uint))
  (map-get? approved-courses { course-id: course-id })
)

;; Get course completion
(define-read-only (get-course-completion (completion-id uint))
  (map-get? course-completions { completion-id: completion-id })
)

;; Get professional's completion by index
(define-read-only (get-professional-completion (professional-id uint) (completion-index uint))
  (map-get? professional-completions { professional-id: professional-id, completion-index: completion-index })
)

;; Calculate premium discount based on compliance
(define-read-only (calculate-compliance-discount (professional-id uint))
  (match (map-get? education-requirements { professional-id: professional-id })
    requirements (let
                   (
                     (compliance-ratio (/ (* (get current-credits requirements) u100) (get required-credits-annual requirements)))
                   )
                   (if (>= compliance-ratio u120) u15  ;; 15% discount for 120%+ compliance
                     (if (>= compliance-ratio u100) u10  ;; 10% discount for full compliance
                       (if (>= compliance-ratio u80) u5   ;; 5% discount for 80%+ compliance
                         u0))))  ;; No discount below 80%
    u0
  )
)

;; Check if professional needs more credits
(define-read-only (get-remaining-credits (professional-id uint))
  (match (map-get? education-requirements { professional-id: professional-id })
    requirements (if (> (get required-credits-annual requirements) (get current-credits requirements))
                   (- (get required-credits-annual requirements) (get current-credits requirements))
                   u0)
    u0
  )
)

;; Private Functions

;; Calculate effective credits with category multiplier
(define-private (calculate-effective-credits (base-credits uint) (multiplier uint))
  (/ (* base-credits multiplier) u100)
)
