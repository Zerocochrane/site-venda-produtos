# 4. Class diagrams

The domain model maps one-to-one to the database tables in [05-database.md](05-database.md) (Prisma models). Diagrams are split by area so they stay readable; the service diagrams show the main backend classes and how they depend on each other.

Notation: `+` public, `-` private, `$` static, `<<enumeration>>`, `<<interface>>`. Money fields are integer cents. Audit fields (`createdAt`, `updatedAt`) are omitted unless relevant.

## 4.1 Users, customers and staff

```mermaid
classDiagram
  direction LR
  class User {
    +UUID id
    +String email
    +String passwordHash
    +String name
    +Role role
    +Boolean isActive
    +Boolean mustChangePassword
    +DateTime lastLoginAt
    +isStaff() Boolean
    +isAdmin() Boolean
  }
  class CustomerProfile {
    +UUID id
    +CustomerType type
    +String fullName
    +String cpf
    +Date birthDate
    +Gender gender
    +String companyName
    +String cnpj
    +String stateRegistration
    +String contactName
    +PjStatus pjStatus
    +String pjRejectionReason
    +Boolean newsletterOptIn
    +DateTime marketingConsentAt
    +priceType() CustomerType
    +age() Int
  }
  class Address {
    +UUID id
    +AddressType type
    +String recipientName
    +String cep
    +String street
    +String number
    +String complement
    +String neighborhood
    +String city
    +String state
    +Boolean isDefault
  }
  class RefreshToken {
    +String tokenHash
    +UUID familyId
    +DateTime expiresAt
    +DateTime revokedAt
  }
  class PasswordResetToken {
    +String tokenHash
    +String purpose
    +DateTime expiresAt
    +DateTime usedAt
  }
  class Role {
    <<enumeration>>
    CUSTOMER
    EMPLOYEE
    ADMIN
  }
  class CustomerType {
    <<enumeration>>
    PF
    PJ
  }
  class PjStatus {
    <<enumeration>>
    PENDING
    APPROVED
    REJECTED
  }
  class Gender {
    <<enumeration>>
    MALE
    FEMALE
    NOT_INFORMED
  }
  User "1" -- "0..1" CustomerProfile : customer data
  User "1" -- "*" Address
  User "1" -- "*" RefreshToken
  User "1" -- "*" PasswordResetToken
  User "0..1" -- "*" User : admin created staff
  User "0..1" -- "*" CustomerProfile : reviewed PJ
  User ..> Role
  CustomerProfile ..> CustomerType
  CustomerProfile ..> PjStatus
  CustomerProfile ..> Gender
```

`CustomerProfile.priceType()` returns `PJ` only when `type = PJ` **and** `pjStatus = APPROVED`; otherwise `PF` (BR-03).

## 4.2 Catalog

```mermaid
classDiagram
  direction LR
  class Category {
    +UUID id
    +String name
    +String slug
    +String path
    +Int depth
    +String seoText
    +Int sortOrder
    +Boolean isActive
    +descendantIds() UUID[]
  }
  class Brand {
    +UUID id
    +String name
    +String slug
    +String logoUrl
  }
  class Product {
    +UUID id
    +String name
    +String slug
    +ProductStatus status
    +String model
    +String description
    +String includedItems
    +String warranty
    +String videoUrl
    +String variantOptionName
    +Int lowStockThreshold
    +Int weightGrams
    +Int lengthCm
    +Int widthCm
    +Int heightCm
    +Boolean isFeatured
    +Boolean isNew
    +Boolean isRental
    +Int rentalPeriodDays
    +DateTime publishedAt
    +missingFieldsForPublish() String[]
    +canPublish() Boolean
  }
  class ProductVariant {
    +UUID id
    +String sku
    +String barcode
    +String optionValue
    +Int pricePfCents
    +Int pricePjCents
    +Int stockQuantity
    +Int lowStockThreshold
    +Boolean isDefault
    +Boolean isActive
    +basePrice(CustomerType) Int
    +effectiveThreshold() Int
    +stockStatus() StockStatus
  }
  class ProductImage {
    +String url
    +String altText
    +Int sortOrder
  }
  class ProductSpec {
    +String label
    +String value
    +Int sortOrder
  }
  class ProductRelation {
    +Int sortOrder
  }
  class ProductStatus {
    <<enumeration>>
    DRAFT
    PUBLISHED
    ARCHIVED
  }
  Category "0..1" -- "*" Category : parent / children
  Category "1" -- "*" Product
  Brand "1" -- "*" Product
  Product "1" *-- "1..*" ProductVariant : sellable items
  Product "1" *-- "1..*" ProductImage
  Product "1" *-- "1..*" ProductSpec
  Product "1" -- "*" ProductRelation : related to
  ProductRelation "*" -- "1" Product : related product
  Product ..> ProductStatus
```

Multiplicities `1..*` for variants, images and specs are required **to publish** (BR-10); a draft can have none.

## 4.3 Promotions and coupons

```mermaid
classDiagram
  direction LR
  class Promotion {
    +UUID id
    +String name
    +String badgeText
    +DiscountType discountType
    +Int discountValue
    +PromotionScope scope
    +CustomerTarget target
    +Boolean includeSubcategories
    +DateTime startsAt
    +DateTime endsAt
    +PromotionStatus status
    +Int priority
    +Int maxUnitsPerOrder
    +appliesTo(CustomerType) Boolean
    +isRunning(DateTime) Boolean
    +discountedPrice(Int listCents) Int
  }
  class PromotionProduct {
    +UUID productId
    +UUID variantId
  }
  class PromotionCategory {
    +UUID categoryId
  }
  class Coupon {
    +String code
    +CouponType type
    +Int value
    +CustomerTarget target
    +Int minOrderCents
    +Int maxUses
    +Int maxUsesPerCustomer
    +Int usesCount
    +Boolean stackWithPromotions
    +DateTime startsAt
    +DateTime endsAt
    +Boolean isActive
    +isValidFor(Cart, CustomerType) Boolean
  }
  class DiscountType {
    <<enumeration>>
    PERCENT
    FIXED
  }
  class PromotionScope {
    <<enumeration>>
    PRODUCTS
    CATEGORIES
  }
  class CustomerTarget {
    <<enumeration>>
    PF
    PJ
    BOTH
  }
  class PromotionStatus {
    <<enumeration>>
    DRAFT
    SCHEDULED
    ACTIVE
    PAUSED
    ENDED
  }
  Promotion "1" *-- "*" PromotionProduct : scope PRODUCTS
  Promotion "1" *-- "*" PromotionCategory : scope CATEGORIES
  PromotionProduct "*" --> "1" Product
  PromotionProduct "*" --> "0..1" ProductVariant
  PromotionCategory "*" --> "1" Category
  Promotion ..> DiscountType
  Promotion ..> PromotionScope
  Promotion ..> CustomerTarget
  Promotion ..> PromotionStatus
  Coupon ..> CustomerTarget
```

## 4.4 Stock

```mermaid
classDiagram
  direction LR
  class ProductVariant {
    +Int stockQuantity
    +Int lowStockThreshold
    +stockStatus() StockStatus
  }
  class StockMovement {
    +UUID id
    +StockMovementType type
    +Int quantity
    +Int balanceAfter
    +String reason
    +DateTime createdAt
  }
  class StockAlertRequest {
    +String email
    +DateTime notifiedAt
  }
  class StockStatus {
    <<enumeration>>
    OK
    LOW
    OUT
  }
  class StockMovementType {
    <<enumeration>>
    INITIAL
    RESTOCK
    SALE
    ORDER_CANCELED
    ADJUSTMENT
    LOSS
    RETURN
  }
  ProductVariant "1" -- "*" StockMovement : ledger
  ProductVariant "1" -- "*" StockAlertRequest : avise-me
  StockMovement "*" --> "0..1" Order : caused by
  StockMovement "*" --> "0..1" User : made by staff
  StockMovement ..> StockMovementType
  ProductVariant ..> StockStatus
```

Invariant: `variant.stockQuantity = Σ movement.quantity` and every `balanceAfter ≥ 0` (AD-05).

## 4.5 Cart, orders, payments and shipping

```mermaid
classDiagram
  direction LR
  class Cart {
    +UUID id
    +String token
    +String cep
    +DateTime expiresAt
  }
  class CartItem {
    +Int quantity
  }
  class Order {
    +UUID id
    +Int number
    +CustomerType customerType
    +OrderStatus status
    +Int subtotalCents
    +Int promotionDiscountCents
    +Int couponDiscountCents
    +Int shippingCents
    +Int totalCents
    +String couponCode
    +String shipCity
    +String shipState
    +Json billingAddress
    +DateTime placedAt
    +DateTime paidAt
    +DateTime canceledAt
    +canTransitionTo(OrderStatus) Boolean
  }
  class OrderItem {
    +String productName
    +String variantLabel
    +String sku
    +Int quantity
    +Int listUnitPriceCents
    +Int unitPriceCents
    +Int discountCents
    +Int totalCents
    +String promotionName
  }
  class OrderStatusHistory {
    +OrderStatus fromStatus
    +OrderStatus toStatus
    +String note
    +DateTime createdAt
  }
  class Payment {
    +PaymentMethod method
    +PaymentStatus status
    +String provider
    +String providerPaymentId
    +String idempotencyKey
    +Int amountCents
    +Int installments
    +String cardBrand
    +String cardLast4
    +String pixCopyPaste
    +DateTime pixExpiresAt
    +DateTime paidAt
    +Int refundedCents
  }
  class PaymentEvent {
    +String providerEventId
    +String eventType
    +Boolean signatureValid
    +Json payload
    +DateTime processedAt
  }
  class Shipment {
    +String carrier
    +String service
    +Int quotedCents
    +Int estimatedDays
    +String trackingCode
    +ShipmentStatus status
  }
  class OrderStatus {
    <<enumeration>>
    PENDING_PAYMENT
    PAID
    INVOICED
    SHIPPED
    DELIVERED
    CANCELED
    REFUNDED
  }
  class PaymentMethod {
    <<enumeration>>
    CREDIT_CARD
    DEBIT_CARD
    PIX
  }
  User "1" -- "0..1" Cart
  Cart "1" *-- "*" CartItem
  CartItem "*" --> "1" ProductVariant
  Cart "*" --> "0..1" Coupon
  User "1" -- "*" Order
  Order "1" *-- "1..*" OrderItem
  Order "1" *-- "*" OrderStatusHistory
  Order "1" -- "*" Payment : attempts
  Payment "1" -- "*" PaymentEvent : webhooks
  Order "1" -- "0..1" Shipment
  OrderItem "*" --> "1" ProductVariant
  OrderItem "*" --> "0..1" Promotion
  Order ..> OrderStatus
  Payment ..> PaymentMethod
```

## 4.6 Content, communication, audit and settings

```mermaid
classDiagram
  direction LR
  class NewsPost {
    +String slug
    +String title
    +String summary
    +String coverImageUrl
    +String content
    +ContentStatus status
    +DateTime publishedAt
  }
  class Page {
    +String slug
    +String title
    +String content
    +Boolean isPublished
  }
  class Banner {
    +String title
    +String imageUrl
    +String linkUrl
    +BannerPosition position
    +DateTime startsAt
    +DateTime endsAt
  }
  class RentalRequest {
    +String name
    +String phone
    +String city
    +Date startDate
    +Int periodDays
    +RentalRequestStatus status
  }
  class ContactMessage {
    +String subject
    +String message
    +ContactMessageStatus status
  }
  class NewsletterSubscriber {
    +String email
    +DateTime consentAt
    +DateTime unsubscribedAt
  }
  class Notification {
    +NotificationType type
    +String title
    +String link
    +Boolean adminsOnly
  }
  class NotificationRead {
    +DateTime readAt
  }
  class AuditLog {
    +String action
    +String entityType
    +String entityId
    +Json before
    +Json after
    +String ip
  }
  class Setting {
    +String key
    +Json value
  }
  User "1" -- "*" NewsPost : author
  User "0..1" -- "*" RentalRequest : handles
  RentalRequest "*" --> "0..1" Product
  User "0..1" -- "*" ContactMessage : handles
  Notification "1" *-- "*" NotificationRead
  NotificationRead "*" --> "1" User
  User "0..1" -- "*" AuditLog : actor
```

## 4.7 Backend services: pricing, promotions and stock

```mermaid
classDiagram
  direction TB
  class PriceResolver {
    -PromotionRepository promotions
    -CategoryRepository categories
    +quote(variant, pricingContext) PriceQuote
    +quoteMany(variants, pricingContext) PriceQuote[]
    -bestPromotion(variant, customerType, now) Promotion
  }
  class PricingContext {
    +CustomerType customerType
    +DateTime now
    +fromUser(user)$ PricingContext
  }
  class PriceQuote {
    +Int listPriceCents
    +Int finalPriceCents
    +Int discountCents
    +Int discountPercent
    +PromotionSummary promotion
    +CustomerType priceType
  }
  class InstallmentCalculator {
    +options(totalCents, settings) InstallmentOption[]
  }
  class PromotionService {
    +create(input, actor) Promotion
    +update(id, input, actor) Promotion
    +preview(input) PromotionPreview
    +pause(id, actor)
    +resume(id, actor)
    +endNow(id, actor)
    +syncStatuses(now) Int
  }
  class StockService {
    +recordMovement(variantId, type, quantity, reason, actor, tx) StockMovement
    +reserveForOrder(items, orderId, tx)
    +releaseForOrder(orderId, tx)
    +restock(variantId, quantity, note, actor) StockMovement
    +adjust(variantId, newQuantity, reason, actor) StockMovement
    +setThreshold(itemId, threshold, actor)
    +list(filters) StockRow[]
    +summary() StockSummary
    -checkAlerts(variant, before, after)
  }
  class StockAlertService {
    +notifyStaff(variant, status)
    +notifyWaitingCustomers(variantId)
    +sendDailyDigest()
  }
  class ProductService {
    +createDraft(input, actor) Product
    +update(id, input, actor) Product
    +publish(id, actor) Product
    +archive(id, actor)
    +validateForPublish(product) FieldError[]
  }
  PriceResolver ..> PricingContext
  PriceResolver ..> PriceQuote
  PromotionService ..> PriceResolver : preview
  ProductService ..> StockService : INITIAL movement
  StockService ..> StockAlertService : LOW / OUT
```

## 4.8 Backend services: checkout, payments and reports

```mermaid
classDiagram
  direction TB
  class CartService {
    +get(cartRef, user) CartView
    +addItem(cartRef, variantId, qty)
    +updateItem(cartRef, itemId, qty)
    +removeItem(cartRef, itemId)
    +applyCoupon(cartRef, code)
    +merge(guestToken, userId)
  }
  class ShippingService {
    +lookupCep(cep) Address
    +quote(items, cep, subtotalCents) ShippingOption[]
  }
  class CheckoutService {
    +placeOrder(input, user) PlacedOrder
    -buildSnapshot(cart, quotes, address) OrderDraft
  }
  class OrderService {
    +changeStatus(orderId, to, note, actor) Order
    +cancel(orderId, reason, actor) Order
    +markPaid(orderId, paidAt) Order
    +listForCustomer(userId) Order[]
  }
  class PaymentService {
    -PaymentProvider provider
    +startPayment(orderId, method, data) PaymentResult
    +handleWebhook(rawBody, headers) void
    +expirePendingPix(now) Int
    +refund(paymentId, amountCents, actor) Payment
  }
  class PaymentProvider {
    <<interface>>
    +name String
    +createCreditCard(req) ProviderPayment
    +createDebitCard(req) ProviderPayment
    +createPix(req) ProviderPixPayment
    +getStatus(providerPaymentId) PaymentStatus
    +refund(providerPaymentId, amountCents) ProviderRefund
    +parseWebhook(rawBody, headers) WebhookEvent
  }
  class FakePaymentProvider
  class GatewayPaymentProvider {
    <<to be chosen>>
  }
  class ReportService {
    +summary(filters) ReportSummary
    +monthly(filters) MonthlyPoint[]
    +bestSellers(filters, by, limit) BestSellerRow[]
    +demographics(filters) Demographics
    +promotions(filters) PromotionReportRow[]
    +export(type, filters, format) Buffer
    -suppressSmallGroups(rows, min) Rows
  }
  CheckoutService ..> CartService
  CheckoutService ..> PriceResolver
  CheckoutService ..> ShippingService
  CheckoutService ..> StockService : reserve
  CheckoutService ..> PaymentService
  PaymentService ..> PaymentProvider
  PaymentProvider <|.. FakePaymentProvider
  PaymentProvider <|.. GatewayPaymentProvider
  PaymentService ..> OrderService : markPaid / cancel
  OrderService ..> StockService : release on cancel
```

## 4.9 Auth and authorization

```mermaid
classDiagram
  direction LR
  class AuthService {
    +registerCustomer(input) User
    +login(email, password, meta) Tokens
    +refresh(refreshToken, meta) Tokens
    +logout(refreshToken)
    +logoutAll(userId)
    +requestPasswordReset(email)
    +resetPassword(token, newPassword)
    +acceptInvite(token, password)
  }
  class TokenService {
    +signAccess(user) String
    +verifyAccess(token) AccessClaims
    +issueRefresh(userId, familyId) String
    +rotateRefresh(token) String
  }
  class AccessClaims {
    +UUID sub
    +Role role
    +CustomerType priceType
    +Int exp
  }
  class StaffService {
    +invite(name, email, role, actor) User
    +changeRole(userId, role, actor)
    +deactivate(userId, actor)
    +reactivate(userId, actor)
  }
  class CustomerService {
    +approvePj(profileId, actor)
    +rejectPj(profileId, reason, actor)
    +updateProfile(userId, input)
    +exportPersonalData(userId) Json
    +anonymize(userId, actor)
  }
  class Permission {
    <<enumeration>>
    PRODUCTS_MANAGE
    NEWS_MANAGE
    PROMOTIONS_MANAGE
    STOCK_MANAGE
    ORDERS_MANAGE
    CUSTOMERS_MANAGE
    CONTENT_ADMIN
    REPORTS_VIEW
    STAFF_MANAGE
    SETTINGS_MANAGE
    AUDIT_VIEW
  }
  AuthService ..> TokenService
  TokenService ..> AccessClaims
  StaffService ..> AuthService : invite email
```

Role → permission mapping (`server/src/lib/permissions.ts`):

| Permission | EMPLOYEE | ADMIN |
|---|:-:|:-:|
| PRODUCTS_MANAGE, NEWS_MANAGE, PROMOTIONS_MANAGE, STOCK_MANAGE, ORDERS_MANAGE, CUSTOMERS_MANAGE | ✅ | ✅ |
| CONTENT_ADMIN (banners, pages, coupons), REPORTS_VIEW, STAFF_MANAGE, SETTINGS_MANAGE, AUDIT_VIEW | ❌ | ✅ |

## 4.10 Frontend components (main)

```mermaid
classDiagram
  direction TB
  class App {
    Router
    QueryClientProvider
    AuthProvider
  }
  class StoreLayout {
    TopBar
    Header
    MegaMenu
    BenefitsStrip
    Footer
    WhatsAppButton
    CookieBanner
  }
  class AdminLayout {
    Sidebar(role)
    Topbar
    NotificationBell
  }
  class ProductCard {
    +product
    +priceQuote
  }
  class Price {
    +PriceQuote quote
    +showInstallments
  }
  class ProductForm {
    +zodSchema productPublishSchema
    +progress()
    +saveDraft()
    +publish()
  }
  class StockPage {
    SummaryCards
    LowStockBanner
    StockTable
    MovementDialog
    HistoryDrawer
  }
  class PromotionForm {
    ScopePicker
    ProductPicker
    CategoryTreePicker
    PreviewTable
  }
  class FinanceReportPage {
    FiltersBar
    KpiCards
    MonthlyChart
    BestSellersTable
    DemographicsCharts
    PromotionsTable
  }
  class RequireRole {
    +roles Role[]
  }
  App --> StoreLayout
  App --> AdminLayout
  StoreLayout --> ProductCard
  ProductCard --> Price
  AdminLayout --> RequireRole
  RequireRole --> ProductForm
  RequireRole --> StockPage
  RequireRole --> PromotionForm
  RequireRole --> FinanceReportPage : ADMIN only
```
