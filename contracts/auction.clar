;; PropBid Auction Contract
;; Decentralized real estate auction system
;; Allows property listings, bidding, settlement, and cancellation
;; Self-contained with no cross-contract calls

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-LISTING-NOT-FOUND (err u101))
(define-constant ERR-AUCTION-ENDED (err u102))
(define-constant ERR-AUCTION-NOT-STARTED (err u103))
(define-constant ERR-BID-TOO-LOW (err u104))
(define-constant ERR-RESERVE-NOT-MET (err u105))
(define-constant ERR-AUCTION-ACTIVE (err u106))
(define-constant ERR-NO-BIDS (err u107))
(define-constant ERR-ALREADY-SETTLED (err u108))
(define-constant ERR-INSUFFICIENT-FUNDS (err u109))
(define-constant ERR-TRANSFER-FAILED (err u110))

;; Fee percentage (5% = 500 basis points)
(define-constant FEE-BASIS-POINTS u500)
(define-constant BASIS-POINTS-DIVISOR u10000)

;; Contract owner/admin
(define-data-var contract-admin principal tx-sender)

;; Global listing counter
(define-data-var listing-counter uint u0)

;; Auction listing data structure
(define-map listings
  { listing-id: uint }
  {
    property-id: (string-ascii 50),
    seller: principal,
    reserve-price: uint,
    start-height: uint,
    end-height: uint,
    current-bid: uint,
    highest-bidder: (optional principal),
    settled: bool,
    cancelled: bool
  }
)

;; Track bidder amounts for refunds
(define-map bid-amounts
  { listing-id: uint, bidder: principal }
  { amount: uint }
)

;; Admin functions
(define-public (set-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-NOT-AUTHORIZED)
    (var-set contract-admin new-admin)
    (ok true)
  )
)

;; Create a new property listing/auction
(define-public (create-listing
    (property-id (string-ascii 50))
    (reserve-price uint)
    (start-height uint)
    (end-height uint)
  )
  (let
    (
      (listing-id (+ (var-get listing-counter) u1))
    )
    (begin
      ;; Validate auction parameters
      (asserts! (> end-height start-height) (err u400))
      (asserts! (> reserve-price u0) (err u401))
      (asserts! (>= start-height stacks-block-height) (err u402))
      
      ;; Create the listing
      (map-set listings
        { listing-id: listing-id }
        {
          property-id: property-id,
          seller: tx-sender,
          reserve-price: reserve-price,
          start-height: start-height,
          end-height: end-height,
          current-bid: u0,
          highest-bidder: none,
          settled: false,
          cancelled: false
        }
      )
      
      ;; Update counter
      (var-set listing-counter listing-id)
      (ok listing-id)
    )
  )
)

;; Place a bid on a listing
(define-public (place-bid (listing-id uint) (bid-amount uint))
  (let
    (
      (listing (unwrap! (map-get? listings { listing-id: listing-id }) ERR-LISTING-NOT-FOUND))
    )
    (begin
      ;; Validate listing state
      (asserts! (not (get cancelled listing)) (err u403))
      (asserts! (not (get settled listing)) ERR-ALREADY-SETTLED)
      (asserts! (>= stacks-block-height (get start-height listing)) ERR-AUCTION-NOT-STARTED)
      (asserts! (< stacks-block-height (get end-height listing)) ERR-AUCTION-ENDED)
      
      ;; Validate bid amount
      (asserts! (>= bid-amount (get reserve-price listing)) ERR-RESERVE-NOT-MET)
      (asserts! (> bid-amount (get current-bid listing)) ERR-BID-TOO-LOW)
      
      ;; Transfer STX to contract
      (try! (stx-transfer? bid-amount tx-sender (as-contract tx-sender)))
      
      ;; Refund previous highest bidder if exists
      (match (get highest-bidder listing)
        prev-bidder
        (let
          (
            (prev-bid-data (unwrap! (map-get? bid-amounts { listing-id: listing-id, bidder: prev-bidder }) (err u404)))
            (prev-amount (get amount prev-bid-data))
          )
          (try! (as-contract (stx-transfer? prev-amount tx-sender prev-bidder)))
        )
        true ;; No previous bidder to refund
      )
      
      ;; Update listing with new bid
      (map-set listings
        { listing-id: listing-id }
        (merge listing {
          current-bid: bid-amount,
          highest-bidder: (some tx-sender)
        })
      )
      
      ;; Track bid amount for this bidder
      (map-set bid-amounts
        { listing-id: listing-id, bidder: tx-sender }
        { amount: bid-amount }
      )
      
      (ok true)
    )
  )
)

;; Settle the auction (can only be called by seller)
(define-public (settle-auction (listing-id uint))
  (let
    (
      (listing (unwrap! (map-get? listings { listing-id: listing-id }) ERR-LISTING-NOT-FOUND))
      (winning-bid (get current-bid listing))
      (admin (var-get contract-admin))
    )
    (begin
      ;; Validate settlement conditions
      (asserts! (is-eq tx-sender (get seller listing)) ERR-NOT-AUTHORIZED)
      (asserts! (not (get cancelled listing)) (err u405))
      (asserts! (not (get settled listing)) ERR-ALREADY-SETTLED)
      (asserts! (>= stacks-block-height (get end-height listing)) (err u406))
      (asserts! (>= winning-bid (get reserve-price listing)) ERR-RESERVE-NOT-MET)
      (asserts! (is-some (get highest-bidder listing)) ERR-NO-BIDS)
      
      ;; Calculate fee and seller amount
      (let
        (
          (fee-amount (/ (* winning-bid FEE-BASIS-POINTS) BASIS-POINTS-DIVISOR))
          (seller-amount (- winning-bid fee-amount))
        )
        ;; Transfer fee to admin
        (try! (as-contract (stx-transfer? fee-amount tx-sender admin)))
        
        ;; Transfer remaining amount to seller
        (try! (as-contract (stx-transfer? seller-amount tx-sender (get seller listing))))
      )
      
      ;; Mark as settled
      (map-set listings
        { listing-id: listing-id }
        (merge listing { settled: true })
      )
      
      (ok true)
    )
  )
)

;; Cancel auction (only seller, only if no bids or before start)
(define-public (cancel-auction (listing-id uint))
  (let
    (
      (listing (unwrap! (map-get? listings { listing-id: listing-id }) ERR-LISTING-NOT-FOUND))
    )
    (begin
      ;; Validate cancellation conditions
      (asserts! (is-eq tx-sender (get seller listing)) ERR-NOT-AUTHORIZED)
      (asserts! (not (get settled listing)) ERR-ALREADY-SETTLED)
      (asserts! (not (get cancelled listing)) (err u407))
      
      ;; Can only cancel if no bids yet or before start
      (asserts!
        (or
          (< stacks-block-height (get start-height listing))
          (is-eq (get current-bid listing) u0)
        )
        ERR-AUCTION-ACTIVE
      )
      
      ;; Refund any existing bid
      (match (get highest-bidder listing)
        bidder
        (let
          (
            (bid-data (unwrap! (map-get? bid-amounts { listing-id: listing-id, bidder: bidder }) (err u408)))
            (bid-amount (get amount bid-data))
          )
          (try! (as-contract (stx-transfer? bid-amount tx-sender bidder)))
        )
        true ;; No bidder to refund
      )
      
      ;; Mark as cancelled
      (map-set listings
        { listing-id: listing-id }
        (merge listing { cancelled: true })
      )
      
      (ok true)
    )
  )
)

;; Read-only functions

;; Get listing details
(define-read-only (get-listing (listing-id uint))
  (map-get? listings { listing-id: listing-id })
)

;; Get current listing counter
(define-read-only (get-listing-count)
  (var-get listing-counter)
)

;; Get contract admin
(define-read-only (get-admin)
  (var-get contract-admin)
)

;; Check if auction is active
(define-read-only (is-auction-active (listing-id uint))
  (match (map-get? listings { listing-id: listing-id })
    listing
    (and
      (not (get settled listing))
      (not (get cancelled listing))
      (>= stacks-block-height (get start-height listing))
      (< stacks-block-height (get end-height listing))
    )
    false
  )
)

;; Get bid amount for a specific bidder
(define-read-only (get-bid-amount (listing-id uint) (bidder principal))
  (map-get? bid-amounts { listing-id: listing-id, bidder: bidder })
)
