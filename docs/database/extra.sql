-- =============================================================================
-- extra.sql: database rules that Prisma's schema language can't express.
-- Append to the FIRST migration (server/prisma/migrations/<ts>_init/migration.sql)
-- right after the SQL that Prisma generates. Requires PostgreSQL 15+.
--
-- If `prisma migrate dev` later proposes to DROP any object defined here
-- (indexes, views), delete those lines from the generated migration.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Extensions and helpers
-- -----------------------------------------------------------------------------
CREATE EXTENSION IF NOT EXISTS unaccent;
CREATE EXTENSION IF NOT EXISTS pg_trgm;

-- unaccent() is not IMMUTABLE, so it can't be used in indexes directly.
CREATE OR REPLACE FUNCTION f_unaccent(text) RETURNS text
  LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT
  AS $$ SELECT public.unaccent('public.unaccent'::regdictionary, $1) $$;

-- -----------------------------------------------------------------------------
-- 2. Customers
-- -----------------------------------------------------------------------------
-- PF needs name, CPF, birth date and gender (used by the demographics report).
-- PJ needs company data and a PJ approval status.
ALTER TABLE "customer_profiles" ADD CONSTRAINT "customer_profiles_type_fields_check" CHECK (
  ("type" = 'PF' AND "full_name" IS NOT NULL AND "cpf" IS NOT NULL
                 AND "birth_date" IS NOT NULL AND "gender" IS NOT NULL
                 AND "cnpj" IS NULL AND "pj_status" IS NULL)
  OR
  ("type" = 'PJ' AND "company_name" IS NOT NULL AND "cnpj" IS NOT NULL
                 AND "state_registration" IS NOT NULL AND "contact_name" IS NOT NULL
                 AND "pj_status" IS NOT NULL AND "cpf" IS NULL)
);
ALTER TABLE "customer_profiles" ADD CONSTRAINT "customer_profiles_cpf_digits_check"
  CHECK ("cpf" IS NULL OR "cpf" ~ '^[0-9]{11}$');
ALTER TABLE "customer_profiles" ADD CONSTRAINT "customer_profiles_cnpj_digits_check"
  CHECK ("cnpj" IS NULL OR "cnpj" ~ '^[0-9]{14}$');
ALTER TABLE "customer_profiles" ADD CONSTRAINT "customer_profiles_birth_date_check"
  CHECK ("birth_date" IS NULL OR "birth_date" BETWEEN DATE '1900-01-01' AND CURRENT_DATE);

ALTER TABLE "addresses" ADD CONSTRAINT "addresses_cep_digits_check" CHECK ("cep" ~ '^[0-9]{8}$');
ALTER TABLE "addresses" ADD CONSTRAINT "addresses_state_check" CHECK ("state" ~ '^[A-Z]{2}$');
-- At most one default address per user and type.
CREATE UNIQUE INDEX "addresses_one_default_per_type"
  ON "addresses" ("user_id", "type") WHERE "is_default";

ALTER TABLE "users" ADD CONSTRAINT "users_email_lowercase_check" CHECK ("email" = lower("email"));

-- -----------------------------------------------------------------------------
-- 3. Catalog
-- -----------------------------------------------------------------------------
ALTER TABLE "categories" ADD CONSTRAINT "categories_depth_check" CHECK ("depth" BETWEEN 0 AND 2);

ALTER TABLE "products" ADD CONSTRAINT "products_low_stock_threshold_check"
  CHECK ("low_stock_threshold" >= 0);
ALTER TABLE "products" ADD CONSTRAINT "products_rental_check"
  CHECK (NOT "is_rental" OR "rental_period_days" > 0);
-- A PUBLISHED product must have every required field. Images, specs and
-- variants are checked by ProductService.publish() (they live in other tables).
ALTER TABLE "products" ADD CONSTRAINT "products_published_complete_check" CHECK (
  "status" <> 'PUBLISHED' OR (
        "description"    IS NOT NULL AND length("description") >= 50
    AND "model"          IS NOT NULL
    AND "included_items" IS NOT NULL
    AND "weight_grams" > 0 AND "length_cm" > 0 AND "width_cm" > 0 AND "height_cm" > 0
    AND "published_at" IS NOT NULL
  )
);

ALTER TABLE "product_variants" ADD CONSTRAINT "product_variants_prices_check"
  CHECK ("price_pf_cents" > 0 AND "price_pj_cents" > 0);
ALTER TABLE "product_variants" ADD CONSTRAINT "product_variants_stock_check"
  CHECK ("stock_quantity" >= 0);
ALTER TABLE "product_variants" ADD CONSTRAINT "product_variants_threshold_check"
  CHECK ("low_stock_threshold" IS NULL OR "low_stock_threshold" >= 0);
ALTER TABLE "product_variants" ADD CONSTRAINT "product_variants_barcode_check"
  CHECK ("barcode" IS NULL OR "barcode" ~ '^[0-9]{8}$|^[0-9]{12,14}$');
-- Exactly one default variant per product.
CREATE UNIQUE INDEX "product_variants_one_default"
  ON "product_variants" ("product_id") WHERE "is_default";

ALTER TABLE "product_relations" ADD CONSTRAINT "product_relations_not_self_check"
  CHECK ("product_id" <> "related_product_id");

-- -----------------------------------------------------------------------------
-- 4. Search (accent-insensitive, Portuguese)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION products_search_vector_update() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE brand_name text;
BEGIN
  SELECT "name" INTO brand_name FROM "brands" WHERE "id" = NEW."brand_id";
  NEW."search_vector" :=
       setweight(to_tsvector('portuguese', f_unaccent(coalesce(NEW."name", ''))), 'A')
    || setweight(to_tsvector('portuguese', f_unaccent(coalesce(brand_name, '') || ' ' || coalesce(NEW."model", ''))), 'B')
    || setweight(to_tsvector('portuguese', f_unaccent(coalesce(regexp_replace(NEW."description", '<[^>]+>', ' ', 'g'), ''))), 'C');
  RETURN NEW;
END $$;

CREATE TRIGGER "products_search_vector_trg"
  BEFORE INSERT OR UPDATE OF "name", "model", "description", "brand_id" ON "products"
  FOR EACH ROW EXECUTE FUNCTION products_search_vector_update();

CREATE INDEX "products_search_vector_idx" ON "products" USING GIN ("search_vector");
-- Autocomplete: trigram match on the unaccented, lower-case name.
CREATE INDEX "products_name_trgm_idx" ON "products" USING GIN (lower(f_unaccent("name")) gin_trgm_ops);

-- -----------------------------------------------------------------------------
-- 5. Promotions and coupons
-- -----------------------------------------------------------------------------
ALTER TABLE "promotions" ADD CONSTRAINT "promotions_period_check" CHECK ("ends_at" > "starts_at");
ALTER TABLE "promotions" ADD CONSTRAINT "promotions_discount_check" CHECK (
  ("discount_type" = 'PERCENT' AND "discount_value" BETWEEN 1 AND 90)
  OR ("discount_type" = 'FIXED' AND "discount_value" > 0)
);
ALTER TABLE "promotions" ADD CONSTRAINT "promotions_max_units_check"
  CHECK ("max_units_per_order" IS NULL OR "max_units_per_order" > 0);
-- NULL variant_id means "all variants": make NULLs collide in the unique key.
DROP INDEX IF EXISTS "promotion_products_promotion_id_product_id_variant_id_key";
CREATE UNIQUE INDEX "promotion_products_promotion_id_product_id_variant_id_key"
  ON "promotion_products" ("promotion_id", "product_id", "variant_id") NULLS NOT DISTINCT;

ALTER TABLE "coupons" ADD CONSTRAINT "coupons_code_upper_check" CHECK ("code" = upper("code"));
ALTER TABLE "coupons" ADD CONSTRAINT "coupons_value_check" CHECK (
  ("type" = 'PERCENT' AND "value" BETWEEN 1 AND 100)
  OR ("type" = 'FIXED' AND "value" > 0)
  OR ("type" = 'FREE_SHIPPING' AND "value" = 0)
);
ALTER TABLE "coupons" ADD CONSTRAINT "coupons_period_check"
  CHECK ("starts_at" IS NULL OR "ends_at" IS NULL OR "ends_at" > "starts_at");

-- -----------------------------------------------------------------------------
-- 6. Stock
-- -----------------------------------------------------------------------------
ALTER TABLE "stock_movements" ADD CONSTRAINT "stock_movements_quantity_check" CHECK ("quantity" <> 0);
ALTER TABLE "stock_movements" ADD CONSTRAINT "stock_movements_balance_check" CHECK ("balance_after" >= 0);
ALTER TABLE "stock_movements" ADD CONSTRAINT "stock_movements_reason_check"
  CHECK ("type" NOT IN ('ADJUSTMENT', 'LOSS', 'RETURN') OR length(coalesce("reason", '')) >= 3);
ALTER TABLE "stock_movements" ADD CONSTRAINT "stock_movements_sign_check" CHECK (
  ("type" IN ('INITIAL', 'RESTOCK', 'ORDER_CANCELED', 'RETURN') AND "quantity" > 0)
  OR ("type" IN ('SALE', 'LOSS') AND "quantity" < 0)
  OR "type" = 'ADJUSTMENT'
);

-- Stock status per sellable item, used by the stock page and alerts.
CREATE OR REPLACE VIEW "v_stock_status" AS
SELECT
  v."id"                                              AS variant_id,
  p."id"                                              AS product_id,
  p."name"                                            AS product_name,
  v."option_value"                                    AS variant_label,
  v."sku",
  p."category_id",
  p."status"                                          AS product_status,
  v."stock_quantity",
  COALESCE(v."low_stock_threshold", p."low_stock_threshold") AS threshold,
  CASE
    WHEN v."stock_quantity" = 0 THEN 'OUT'
    WHEN v."stock_quantity" <= COALESCE(v."low_stock_threshold", p."low_stock_threshold") THEN 'LOW'
    ELSE 'OK'
  END                                                 AS stock_status
FROM "product_variants" v
JOIN "products" p ON p."id" = v."product_id"
WHERE v."is_active" AND p."status" <> 'ARCHIVED';

-- -----------------------------------------------------------------------------
-- 7. Cart, orders, payments
-- -----------------------------------------------------------------------------
ALTER TABLE "carts" ADD CONSTRAINT "carts_owner_check" CHECK ("user_id" IS NOT NULL OR "token" IS NOT NULL);
ALTER TABLE "cart_items" ADD CONSTRAINT "cart_items_quantity_check" CHECK ("quantity" > 0);

ALTER TABLE "orders" ADD CONSTRAINT "orders_amounts_check" CHECK (
  "subtotal_cents" >= 0 AND "promotion_discount_cents" >= 0 AND "coupon_discount_cents" >= 0
  AND "shipping_cents" >= 0
  AND "total_cents" = "subtotal_cents" - "promotion_discount_cents" - "coupon_discount_cents" + "shipping_cents"
  AND "total_cents" >= 0
);
ALTER TABLE "orders" ADD CONSTRAINT "orders_paid_at_check"
  CHECK ("status" IN ('PENDING_PAYMENT', 'CANCELED') OR "paid_at" IS NOT NULL);

ALTER TABLE "order_items" ADD CONSTRAINT "order_items_amounts_check" CHECK (
  "quantity" > 0
  AND "unit_price_cents" > 0 AND "unit_price_cents" <= "list_unit_price_cents"
  AND "discount_cents" = ("list_unit_price_cents" - "unit_price_cents") * "quantity"
  AND "total_cents" = "unit_price_cents" * "quantity"
);

ALTER TABLE "payments" ADD CONSTRAINT "payments_installments_check" CHECK (
  "installments" BETWEEN 1 AND 12
  AND ("method" = 'CREDIT_CARD' OR "installments" = 1)
);
ALTER TABLE "payments" ADD CONSTRAINT "payments_amount_check"
  CHECK ("amount_cents" > 0 AND "refunded_cents" BETWEEN 0 AND "amount_cents");
ALTER TABLE "payments" ADD CONSTRAINT "payments_pix_check"
  CHECK ("method" <> 'PIX' OR "status" <> 'PENDING' OR "pix_expires_at" IS NOT NULL);

-- Paid order lines: the base of every finance report.
CREATE OR REPLACE VIEW "v_paid_order_items" AS
SELECT
  o."id"            AS order_id,
  o."number"        AS order_number,
  o."user_id",
  o."customer_type",
  o."paid_at",
  (o."paid_at" AT TIME ZONE 'America/Sao_Paulo')::date AS paid_date_brt,
  o."ship_city",
  o."ship_state",
  i."product_id",
  i."variant_id",
  i."category_id",
  i."product_name",
  i."quantity",
  i."list_unit_price_cents",
  i."unit_price_cents",
  i."discount_cents",
  i."total_cents",
  i."promotion_id"
FROM "orders" o
JOIN "order_items" i ON i."order_id" = o."id"
WHERE o."status" IN ('PAID', 'INVOICED', 'SHIPPED', 'DELIVERED');

-- -----------------------------------------------------------------------------
-- 8. Append-only tables: block UPDATE and DELETE
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION forbid_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION '% is append-only', TG_TABLE_NAME;
END $$;

CREATE TRIGGER "audit_logs_append_only" BEFORE UPDATE OR DELETE ON "audit_logs"
  FOR EACH ROW EXECUTE FUNCTION forbid_change();
CREATE TRIGGER "stock_movements_append_only" BEFORE UPDATE OR DELETE ON "stock_movements"
  FOR EACH ROW EXECUTE FUNCTION forbid_change();
