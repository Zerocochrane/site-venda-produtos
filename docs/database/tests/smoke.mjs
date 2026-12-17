// Smoke test for the database rules: loads schema.sql + extra.sql into PGlite
// (PostgreSQL in WebAssembly) and checks the business rules with real inserts.
// Run: npm i @electric-sql/pglite && node docs/database/tests/smoke.mjs docs/database
import { PGlite } from '@electric-sql/pglite';
import { unaccent } from '@electric-sql/pglite/contrib/unaccent';
import { pg_trgm } from '@electric-sql/pglite/contrib/pg_trgm';
import fs from 'fs';
const dir = process.argv[2];
const db = new PGlite({ extensions: { unaccent, pg_trgm } });
await db.exec(fs.readFileSync(`${dir}/schema.sql`, 'utf8'));
await db.exec(fs.readFileSync(`${dir}/extra.sql`, 'utf8'));
const tables = await db.query(`select count(*)::int n from information_schema.tables where table_schema='public' and table_type='BASE TABLE'`);
const views = await db.query(`select count(*)::int n from information_schema.views where table_schema='public'`);
console.log('tables', tables.rows[0].n, 'views', views.rows[0].n);

let pass = 0, fail = 0;
const ok = async (name, sql) => { try { await db.exec(sql); pass++; console.log('  ok   ', name); } catch (e) { fail++; console.log('  FAIL ', name, '->', e.message); } };
const rejects = async (name, sql) => { try { await db.exec('SAVEPOINT s;' + sql); fail++; console.log('  FAIL (accepted)', name); await db.exec('ROLLBACK TO s;'); } catch (e) { pass++; console.log('  ok    rejected:', name, '-', e.message.slice(0, 80)); await db.exec('ROLLBACK TO s;').catch(() => {}); } };
await db.exec('BEGIN');

const U = (n) => `00000000-0000-0000-0000-${String(n).padStart(12, '0')}`;
await ok('admin user', `insert into users(id,email,name,role,updated_at) values ('${U(1)}','admin@prohospital.com.br','Admin','ADMIN',now())`);
await ok('PF customer', `insert into users(id,email,name,updated_at) values ('${U(2)}','ana@ex.com','Ana',now());
  insert into customer_profiles(id,user_id,type,full_name,cpf,birth_date,gender,updated_at) values ('${U(3)}','${U(2)}','PF','Ana Lima','12345678909','1985-04-10','FEMALE',now())`);
await rejects('PF without birth date', `insert into users(id,email,name,updated_at) values ('${U(4)}','b@ex.com','B',now());
  insert into customer_profiles(id,user_id,type,full_name,cpf,gender,updated_at) values ('${U(5)}','${U(4)}','PF','B','11122233344','MALE',now())`);
await ok('PJ customer pending', `insert into users(id,email,name,updated_at) values ('${U(6)}','compras@clinica.com','Clinica',now());
  insert into customer_profiles(id,user_id,type,company_name,cnpj,state_registration,contact_name,pj_status,updated_at) values ('${U(7)}','${U(6)}','PJ','Clinica X Ltda','12345678000199','ISENTO','Carlos','PENDING',now())`);
await rejects('upper-case email', `insert into users(id,email,name,updated_at) values ('${U(8)}','X@EX.COM','X',now())`);

await ok('category + brand', `insert into categories(id,name,slug,path,updated_at) values ('${U(10)}','Curativos','curativos','curativos',now());
  insert into categories(id,parent_id,name,slug,path,depth,updated_at) values ('${U(11)}','${U(10)}','Espumas','espumas','curativos/espumas',1,now());
  insert into brands(id,name,slug,updated_at) values ('${U(12)}','Convatec','convatec',now())`);
await ok('draft product (incomplete is allowed)', `insert into products(id,name,slug,category_id,brand_id,low_stock_threshold,created_by_id,updated_by_id,updated_at)
  values ('${U(20)}','Curativo Aquacel Foam 15 x 15 cm','curativo-aquacel-foam','${U(11)}','${U(12)}',5,'${U(1)}','${U(1)}',now())`);
await rejects('publish incomplete product', `update products set status='PUBLISHED' where id='${U(20)}'`);
await ok('complete + publish product', `update products set description=repeat('Curativo de espuma com tecnologia Hydrofiber. ',3), model='15x15', included_items='1 unidade',
  weight_grams=50,length_cm=20,width_cm=20,height_cm=2,status='PUBLISHED',published_at=now() where id='${U(20)}'`);
await ok('default variant with PF/PJ prices', `insert into product_variants(id,product_id,sku,barcode,price_pf_cents,price_pj_cents,stock_quantity,is_default,updated_at)
  values ('${U(21)}','${U(20)}','AQF-1515','7891234567895',18750,16900,10,true,now())`);
await rejects('variant without PJ price', `insert into product_variants(id,product_id,sku,price_pf_cents,price_pj_cents,updated_at) values ('${U(22)}','${U(20)}','X1',100,0,now())`);
await rejects('second default variant', `insert into product_variants(id,product_id,sku,price_pf_cents,price_pj_cents,is_default,updated_at) values ('${U(23)}','${U(20)}','X2',100,90,true,now())`);
await rejects('negative stock', `update product_variants set stock_quantity=-1 where id='${U(21)}'`);

const s = await db.query(`select name from products where search_vector @@ plainto_tsquery('portuguese', f_unaccent('espuma convatec'))`);
s.rows.length ? (pass++, console.log('  ok    search "espuma convatec" ->', s.rows[0].name)) : (fail++, console.log('  FAIL search'));
const t = await db.query(`select name from products where lower(f_unaccent(name)) % 'curativo aquacel'`);
t.rows.length ? (pass++, console.log('  ok    trigram autocomplete')) : (fail++, console.log('  FAIL trigram'));

await ok('stock: sale movement', `insert into stock_movements(id,variant_id,type,quantity,balance_after) values ('${U(30)}','${U(21)}','SALE',-6,4); update product_variants set stock_quantity=4 where id='${U(21)}'`);
const st = await db.query(`select stock_status, threshold from v_stock_status where variant_id='${U(21)}'`);
st.rows[0].stock_status === 'LOW' ? (pass++, console.log('  ok    v_stock_status = LOW (4 <= 5)')) : (fail++, console.log('  FAIL stock status', st.rows));
await rejects('adjustment without reason', `insert into stock_movements(id,variant_id,type,quantity,balance_after) values ('${U(31)}','${U(21)}','ADJUSTMENT',-1,3)`);
await rejects('restock with negative quantity', `insert into stock_movements(id,variant_id,type,quantity,balance_after,reason) values ('${U(32)}','${U(21)}','RESTOCK',-1,3,'x')`);
await rejects('edit a stock movement', `update stock_movements set quantity=-1 where id='${U(30)}'`);

await ok('promotion by category, PJ only', `insert into promotions(id,name,badge_text,discount_type,discount_value,scope,target,starts_at,ends_at,status,created_by_id,updated_by_id,updated_at)
  values ('${U(40)}','Semana dos curativos','OFERTA','PERCENT',15,'CATEGORIES','PJ',now(),now()+interval '7 days','ACTIVE','${U(1)}','${U(1)}',now());
  insert into promotion_categories values ('${U(40)}','${U(10)}')`);
await rejects('promotion 95% off', `insert into promotions(id,name,discount_type,discount_value,scope,starts_at,ends_at,created_by_id,updated_by_id,updated_at)
  values ('${U(41)}','x','PERCENT',95,'PRODUCTS',now(),now()+interval '1 day','${U(1)}','${U(1)}',now())`);
await rejects('promotion ending before it starts', `insert into promotions(id,name,discount_type,discount_value,scope,starts_at,ends_at,created_by_id,updated_by_id,updated_at)
  values ('${U(42)}','x','FIXED',100,'PRODUCTS',now(),now()-interval '1 day','${U(1)}','${U(1)}',now())`);
await ok('promotion product (all variants)', `insert into promotions(id,name,discount_type,discount_value,scope,starts_at,ends_at,created_by_id,updated_by_id,updated_at)
  values ('${U(43)}','y','FIXED',1000,'PRODUCTS',now(),now()+interval '1 day','${U(1)}','${U(1)}',now());
  insert into promotion_products(id,promotion_id,product_id) values ('${U(44)}','${U(43)}','${U(20)}')`);
await rejects('same product twice in a promotion', `insert into promotion_products(id,promotion_id,product_id) values ('${U(45)}','${U(43)}','${U(20)}')`);

await ok('paid order (PF) with snapshot', `insert into orders(id,user_id,customer_type,status,subtotal_cents,promotion_discount_cents,shipping_cents,total_cents,
  ship_recipient_name,ship_cep,ship_street,ship_number,ship_neighborhood,ship_city,ship_state,paid_at,updated_at)
  values ('${U(50)}','${U(2)}','PF','PAID',37500,2000,0,35500,'Ana','60000000','Rua A','10','Centro','Fortaleza','CE',now(),now());
  insert into order_items(id,order_id,product_id,variant_id,category_id,product_name,sku,quantity,list_unit_price_cents,unit_price_cents,discount_cents,total_cents,promotion_id)
  values ('${U(51)}','${U(50)}','${U(20)}','${U(21)}','${U(11)}','Curativo Aquacel Foam','AQF-1515',2,18750,17750,2000,35500,'${U(43)}')`);
await rejects('order total that does not add up', `update orders set total_cents=1 where id='${U(50)}'`);
await rejects('paid order without paid_at', `update orders set paid_at=null where id='${U(50)}'`);
await ok('credit card payment 3x', `insert into payments(id,order_id,method,status,provider,idempotency_key,amount_cents,installments,updated_at)
  values ('${U(60)}','${U(50)}','CREDIT_CARD','PAID','fake','k1',35500,3,now())`);
await rejects('debit card in 3 installments', `insert into payments(id,order_id,method,provider,idempotency_key,amount_cents,installments,updated_at)
  values ('${U(61)}','${U(50)}','DEBIT_CARD','fake','k2',35500,3,now())`);
await rejects('pending Pix without expiry', `insert into payments(id,order_id,method,provider,idempotency_key,amount_cents,updated_at)
  values ('${U(62)}','${U(50)}','PIX','fake','k3',35500,now())`);
await rejects('boleto payment method', `insert into payments(id,order_id,method,provider,idempotency_key,amount_cents,updated_at) values ('${U(63)}','${U(50)}','BOLETO','fake','k4',1,now())`);

const r = await db.query(`select customer_type, sum(quantity)::int units, sum(total_cents)::int revenue from v_paid_order_items group by 1`);
r.rows[0].units === 2 ? (pass++, console.log('  ok    report view:', JSON.stringify(r.rows))) : (fail++, console.log('  FAIL report', r.rows));
await ok('audit log insert', `insert into audit_logs(id,actor_id,action,entity_type,entity_id) values ('${U(70)}','${U(1)}','product.publish','product','${U(20)}')`);
await rejects('delete audit log', `delete from audit_logs where id='${U(70)}'`);

await db.exec('ROLLBACK');
console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
