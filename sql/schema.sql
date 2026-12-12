-- =========================================================
-- 봉평옹심이 테이블 주문 — Supabase DB 설정
-- Supabase 대시보드 > SQL Editor 에 전체를 붙여넣고 Run 한 번.
-- 다시 실행해도 되도록 작성됨 (메뉴 데이터는 덮어씀).
-- =========================================================

-- 1. 테이블 --------------------------------------------------

create table if not exists menus (
  id           text primary key,
  section      int  not null,               -- 0 식사, 1 전·만두, 2 음료·밥, 3 술
  sort         int  not null default 0,
  name         text not null,
  price        int  not null check (price >= 0),
  icon         text not null default 'bowl',
  style        text,                        -- 그림 색상(화면용)
  description  text,
  tag          text,
  options      jsonb,                       -- [{"n":"옵션명","a":추가금액}]
  two_col      boolean not null default false,
  season_from  int check (season_from between 1 and 12),
  season_to    int check (season_to between 1 and 12),
  sold_out     boolean not null default false
);

create table if not exists orders (
  id          bigint generated always as identity primary key,
  table_no    int  not null check (table_no between 1 and 99),
  status      text not null default 'new'
              check (status in ('new','served','paid','canceled')),
  total       int  not null default 0,
  created_at  timestamptz not null default now()
);
create index if not exists orders_status_idx on orders (status, created_at desc);
create index if not exists orders_table_idx  on orders (table_no, created_at desc);

create table if not exists order_items (
  id          bigint generated always as identity primary key,
  order_id    bigint not null references orders(id) on delete cascade,
  menu_id     text   references menus(id),
  name        text   not null,
  qty         int    not null check (qty between 1 and 50),
  unit_price  int    not null
);
create index if not exists order_items_order_idx on order_items (order_id);

create table if not exists calls (
  id          bigint generated always as identity primary key,
  table_no    int  not null check (table_no between 1 and 99),
  done        boolean not null default false,
  created_at  timestamptz not null default now()
);

-- 2. 보안(RLS) ------------------------------------------------
-- 손님(로그인 없음 = anon): 메뉴 보기 + 아래 함수 호출만 가능
-- 사장님(로그인 = authenticated): 주문·호출·메뉴 품절 관리

alter table menus       enable row level security;
alter table orders      enable row level security;
alter table order_items enable row level security;
alter table calls       enable row level security;

drop policy if exists "menus read"    on menus;
drop policy if exists "menus owner"   on menus;
drop policy if exists "orders owner"  on orders;
drop policy if exists "items owner"   on order_items;
drop policy if exists "calls owner"   on calls;

create policy "menus read"   on menus       for select to anon, authenticated using (true);
create policy "menus owner"  on menus       for update to authenticated using (true) with check (true);
create policy "orders owner" on orders      for all    to authenticated using (true) with check (true);
create policy "items owner"  on order_items for all    to authenticated using (true) with check (true);
create policy "calls owner"  on calls       for all    to authenticated using (true) with check (true);

-- 2-1. 접근 권한(GRANT) ----------------------------------------
-- 2026년 5월 이후 만든 Supabase 프로젝트는 새 테이블을 자동으로 열어 주지 않아서
-- 직접 권한을 줘야 화면에서 읽을 수 있음. (RLS 규칙은 그대로 적용됨)
grant usage on schema public to anon, authenticated;
grant select on menus to anon, authenticated;
grant update (sold_out) on menus to authenticated;
grant select, update on orders to authenticated;
grant select on order_items to authenticated;
grant select, update on calls to authenticated;

-- 3. 손님용 함수 ----------------------------------------------
-- 가격은 화면이 보낸 값이 아니라 DB 메뉴판으로 다시 계산함 (금액 조작 방지)

create or replace function place_order(p_table int, p_items jsonb)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order bigint;
  v_total int := 0;
  v_month int := extract(month from now() at time zone 'Asia/Seoul');
  it      jsonb;
  m       menus%rowtype;
  op      jsonb;
  v_qty   int;
  v_price int;
  v_name  text;
begin
  if p_table is null or p_table not between 1 and 99 then
    raise exception '테이블 번호가 올바르지 않아요';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array'
     or jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 30 then
    raise exception '주문 메뉴가 올바르지 않아요';
  end if;

  insert into orders (table_no) values (p_table) returning id into v_order;

  for it in select value from jsonb_array_elements(p_items) loop
    select * into m from menus where id = it->>'id';
    if not found then raise exception '없는 메뉴예요'; end if;
    if m.sold_out then raise exception '%: 오늘은 다 팔렸어요', m.name; end if;
    if m.season_from is not null
       and not (v_month between m.season_from and m.season_to) then
      raise exception '%: 지금은 팔지 않아요', m.name;
    end if;

    v_qty := coalesce((it->>'qty')::int, 0);
    if v_qty not between 1 and 50 then raise exception '수량이 올바르지 않아요'; end if;

    v_price := m.price;
    v_name  := m.name;
    op      := null;
    if m.options is not null then
      select value into op from jsonb_array_elements(m.options)
       where value->>'n' = it->>'opt' limit 1;
      if op is null then raise exception '%: 옵션을 골라 주세요', m.name; end if;
      v_price := v_price + coalesce((op->>'a')::int, 0);
      v_name  := op->>'n';
    end if;

    insert into order_items (order_id, menu_id, name, qty, unit_price)
    values (v_order, m.id, v_name, v_qty, v_price);
    v_total := v_total + v_price * v_qty;
  end loop;

  update orders set total = v_total where id = v_order;
  return v_order;
end;
$$;

create or replace function call_staff(p_table int)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_table is null or p_table not between 1 and 99 then
    raise exception '테이블 번호가 올바르지 않아요';
  end if;
  -- 같은 테이블이 확인 안 된 호출을 이미 갖고 있으면 시간만 갱신 (연타 방지)
  update calls set created_at = now() where table_no = p_table and not done;
  if not found then
    insert into calls (table_no) values (p_table);
  end if;
end;
$$;

-- 아직 계산하지 않은 이 테이블의 주문 내역 (손님 '주문 내역' 버튼)
create or replace function table_history(p_table int)
returns table (name text, qty bigint, unit_price int)
language sql
security definer
set search_path = public
as $$
  select i.name, sum(i.qty), i.unit_price
    from orders o join order_items i on i.order_id = o.id
   where o.table_no = p_table
     and o.status in ('new','served')
     and o.created_at > now() - interval '12 hours'
   group by i.name, i.unit_price
   order by min(i.id);
$$;

revoke all on function place_order(int, jsonb) from public;
revoke all on function call_staff(int)         from public;
revoke all on function table_history(int)      from public;
grant execute on function place_order(int, jsonb) to anon, authenticated;
grant execute on function call_staff(int)         to anon, authenticated;
grant execute on function table_history(int)      to anon, authenticated;

-- 4. 실시간(사장님 화면에 새 주문 바로 뜨게) ------------------
do $$
begin
  begin alter publication supabase_realtime add table orders;      exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table calls;       exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table menus;       exception when duplicate_object then null; end;
end $$;

-- 5. 메뉴 데이터 (메뉴판 기준) --------------------------------
insert into menus (id, section, sort, name, price, icon, style, description, tag, options, two_col, season_from, season_to) values
 ('m1',0,1,'메밀칼국수',  10000,'bowl',null,null,'곱빼기 가능','[{"n":"메밀칼국수"},{"n":"메밀칼국수 곱빼기","a":2000}]',false,null,null),
 ('m2',0,2,'옹심이칼국수',11000,'bowl','--soup:#e6d4b4;--nd:#c9a77d',null,'곱빼기 가능','[{"n":"옹심이칼국수"},{"n":"옹심이칼국수 곱빼기","a":2000}]',false,null,null),
 ('m3',0,3,'옹심이만',    12000,'bowl','--soup:#efe3cc;--nd:#f8f2e6','칼국수 없이 옹심이만',null,null,false,null,null),
 ('m4',0,4,'막국수',      11000,'bowl','--soup:#c0563a;--nd:#7a5236','물 / 비빔','곱빼기 가능','[{"n":"물막국수"},{"n":"물막국수 곱빼기","a":2000},{"n":"비빔막국수"},{"n":"비빔막국수 곱빼기","a":2000}]',true,null,null),
 ('m5',0,5,'도토리냉묵밥',11000,'bowl','--soup:#e9dcc2;--nd:#5a3c2a','여름 메뉴',null,null,false,5,9),
 ('s1',1,1,'메밀전병',    12000,'roll',null,null,null,null,false,null,null),
 ('s2',1,2,'메밀전',      11000,'jeon',null,null,null,null,false,null,null),
 ('s3',1,3,'메밀왕만두',   6000,'dump','--dp:#e3d3b8',null,null,null,false,null,null),
 ('s4',1,4,'김치왕만두',   6000,'dump','--dp:#f0d4c4',null,null,null,false,null,null),
 ('s5',1,5,'갈비만두',     6000,'dump','--dp:#ead9c0',null,null,null,false,null,null),
 ('d1',2,1,'공기밥',       1000,'rice',null,'쌀밥 / 보리밥',null,'[{"n":"쌀밥"},{"n":"보리밥"}]',false,null,null),
 ('d2',2,2,'콜라',         2000,'can','--cn:#c62f2f',null,null,null,false,null,null),
 ('d6',2,3,'사이다',       2000,'can','--cn:#2e8b57',null,null,null,false,null,null),
 ('d7',2,4,'식혜',         2000,'can','--cn:#c9a46a',null,null,null,false,null,null),
 ('d3',3,1,'맥주',         5000,'bottle',null,null,null,null,false,null,null),
 ('d4',3,2,'소주',         5000,'bottle','--bt:#3f8a4f;--lb:#e6f2e6',null,null,null,false,null,null),
 ('d5',3,3,'막걸리',       4000,'bottle','--bt:#ece6da;--lb:#3a6ea8',null,null,null,false,null,null)
on conflict (id) do update set
  section=excluded.section, sort=excluded.sort, name=excluded.name, price=excluded.price,
  icon=excluded.icon, style=excluded.style, description=excluded.description, tag=excluded.tag,
  options=excluded.options, two_col=excluded.two_col,
  season_from=excluded.season_from, season_to=excluded.season_to;

-- 6. 지출 기록 (사장님만) ---------------------------------------

create table if not exists expenses (
  id         bigint generated always as identity primary key,
  spent_on   date not null default (now() at time zone 'Asia/Seoul')::date,
  category   text not null check (category in ('재료비','음료·주류','관리비','기타')),
  memo       text check (char_length(memo) <= 100),
  amount     int  not null check (amount > 0 and amount <= 100000000),
  created_at timestamptz not null default now()
);
create index if not exists expenses_date_idx on expenses (spent_on);

alter table expenses enable row level security;
drop policy if exists "expenses owner" on expenses;
create policy "expenses owner" on expenses for all to authenticated using (true) with check (true);

grant select, insert, update, delete on expenses to authenticated;


-- =========================================================
-- 6. 주문 수정 · 취소 (2026-12-02 추가)
-- Supabase SQL Editor에서 한 번 실행하세요. 다시 실행해도 괜찮습니다.
-- 로그인한 직원(카운터 · 사장님 휴대폰)만 쓸 수 있고, 손님 화면에서는 쓸 수 없습니다.

alter table orders add column if not exists changed_at timestamptz;

-- 주문 수정: 기존 메뉴 수량 바꾸기(0이면 빼기) + 메뉴 추가
--   p_keep: [{"item": order_items.id, "qty": 새 수량}]
--   p_add : [{"id": 메뉴 id, "opt": 옵션명(있을 때), "qty": 수량}]  ← place_order 와 같은 형식
create or replace function edit_order(p_order bigint, p_keep jsonb, p_add jsonb)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  o       orders%rowtype;
  it      jsonb;
  m       menus%rowtype;
  op      jsonb;
  v_qty   int;
  v_price int;
  v_name  text;
  v_total int;
  v_added boolean := false;
  v_month int := extract(month from now() at time zone 'Asia/Seoul');
begin
  if auth.uid() is null then raise exception '로그인이 필요해요'; end if;

  select * into o from orders where id = p_order for update;
  if not found then raise exception '없는 주문이에요'; end if;
  if o.status not in ('new','served') then
    raise exception '계산이 끝났거나 취소된 주문은 고칠 수 없어요';
  end if;

  for it in select value from jsonb_array_elements(coalesce(p_keep, '[]'::jsonb)) loop
    v_qty := coalesce((it->>'qty')::int, -1);
    if v_qty not between 0 and 50 then raise exception '수량이 올바르지 않아요'; end if;
    if v_qty = 0 then
      delete from order_items where id = (it->>'item')::bigint and order_id = p_order;
    else
      update order_items set qty = v_qty where id = (it->>'item')::bigint and order_id = p_order;
    end if;
  end loop;

  for it in select value from jsonb_array_elements(coalesce(p_add, '[]'::jsonb)) loop
    select * into m from menus where id = it->>'id';
    if not found then raise exception '없는 메뉴예요'; end if;
    if m.sold_out then raise exception '%: 오늘은 다 팔렸어요', m.name; end if;
    if m.season_from is not null and not (v_month between m.season_from and m.season_to) then
      raise exception '%: 지금은 팔지 않아요', m.name;
    end if;
    v_qty := coalesce((it->>'qty')::int, 0);
    if v_qty not between 1 and 50 then raise exception '수량이 올바르지 않아요'; end if;
    v_price := m.price; v_name := m.name; op := null;
    if m.options is not null then
      select value into op from jsonb_array_elements(m.options) where value->>'n' = it->>'opt' limit 1;
      if op is null then raise exception '%: 옵션을 골라 주세요', m.name; end if;
      v_price := v_price + coalesce((op->>'a')::int, 0);
      v_name  := op->>'n';
    end if;
    insert into order_items (order_id, menu_id, name, qty, unit_price)
    values (p_order, m.id, v_name, v_qty, v_price);
    v_added := true;
  end loop;

  if not exists (select 1 from order_items where order_id = p_order) then
    raise exception '메뉴를 모두 빼려면 "주문 취소"를 눌러 주세요';
  end if;

  select coalesce(sum(qty * unit_price), 0) into v_total from order_items where order_id = p_order;
  update orders
     set total = v_total,
         changed_at = now(),
         status = case when v_added then 'new' else status end   -- 메뉴가 추가되면 주방에 다시 뜨게
   where id = p_order;
  return v_total;
end;
$$;

-- 주문 취소: 주방 화면에 15분 동안 '취소' 카드로 남음
create or replace function cancel_order(p_order bigint)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then raise exception '로그인이 필요해요'; end if;
  update orders set status = 'canceled', changed_at = now()
   where id = p_order and status in ('new','served');
  if not found then raise exception '계산이 끝났거나 이미 취소된 주문이에요'; end if;
end;
$$;

revoke all on function edit_order(bigint, jsonb, jsonb) from public, anon;
revoke all on function cancel_order(bigint)             from public, anon;
grant execute on function edit_order(bigint, jsonb, jsonb) to authenticated;
grant execute on function cancel_order(bigint)             to authenticated;


-- =========================================================
-- 7. 분할 좌석 · 자리 이동(합석) (2026-12-02 추가)
-- Supabase SQL Editor에서 한 번 실행하세요. 다시 실행해도 괜찮습니다.
-- add-edit-cancel.sql 을 먼저 실행한 뒤에 실행하세요.

-- 분할 좌석 번호: 비어 있으면 테이블 전체, 1~4 이면 그 테이블을 4칸으로 나눈 자리
alter table orders add column if not exists seat smallint;
alter table orders drop constraint if exists orders_seat_chk;
alter table orders add constraint orders_seat_chk check (seat is null or seat between 1 and 4);

-- 주문을 다른 자리로 옮기기 (합석 · 자리 이동 · 분할 좌석 지정에 같이 씀)
--   p_ids : 옮길 주문 id 목록
--   p_to  : 옮겨 갈 테이블 번호 (1~16, 포장 51~54, 대기 61~64)
--   p_seat: 분할 좌석 번호 1~4, 비우면 테이블 전체로 합쳐짐
--   p_mark: true 면 주방에 '변경됨' 표시 (새로 넣은 분할 주문에 자리만 정할 때는 false)
drop function if exists move_orders(bigint[], int, int);
create or replace function move_orders(p_ids bigint[], p_to int, p_seat int default null, p_mark boolean default true)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare n int;
begin
  if auth.uid() is null then raise exception '로그인이 필요해요'; end if;
  if p_to is null or p_to < 1 or p_to > 99 then raise exception '자리 번호가 올바르지 않아요'; end if;
  if p_seat is not null and p_seat not between 1 and 4 then raise exception '분할 자리는 1~4번만 있어요'; end if;
  update orders
     set table_no = p_to, seat = p_seat, changed_at = case when p_mark then now() else changed_at end
   where id = any(p_ids) and status in ('new','served');
  get diagnostics n = row_count;
  if n = 0 then raise exception '옮길 수 있는 주문이 없어요 (계산이 끝났거나 취소된 주문)'; end if;
  return n;
end;
$$;

revoke all on function move_orders(bigint[], int, int, boolean) from public, anon;
grant execute on function move_orders(bigint[], int, int, boolean) to authenticated;


-- =========================================================
-- 8. 매출전표 (2026-12-02 추가)
-- Supabase SQL Editor에서 + New query 로 빈 창을 열고 한 번 실행하세요. 다시 실행해도 괜찮습니다.
-- 로그인한 직원(사장님)만 보고 쓸 수 있고, 손님 화면에서는 접근할 수 없습니다.

create table if not exists sales_slips (
  day        date primary key,                                   -- 하루에 전표 하나
  card       int  not null default 0 check (card     between 0 and 1000000000),
  cash       int  not null default 0 check (cash     between 0 and 1000000000),
  transfer   int  not null default 0 check (transfer between 0 and 1000000000),
  etc        int  not null default 0 check (etc      between 0 and 1000000000),
  guests     int  check (guests between 0 and 10000),           -- 손님 수 (선택)
  memo       text check (char_length(memo) <= 200),
  updated_at timestamptz not null default now()
);

alter table sales_slips enable row level security;
drop policy if exists "slips owner" on sales_slips;
create policy "slips owner" on sales_slips for all to authenticated using (true) with check (true);

grant select, insert, update, delete on sales_slips to authenticated;
-- 2026-12-11 주방: 메뉴별 '음식 나감'
-- Supabase SQL Editor에서 새 쿼리 탭을 열고 이 내용만 붙여 넣어 실행하세요.
alter table order_items add column if not exists served_at timestamptz;
grant update (served_at) on order_items to authenticated;
-- 2026-12-12 선결제 표시: 주문할 때 미리 계산한 주문
-- Supabase SQL Editor에서 새 쿼리 탭을 열고 이 내용만 붙여 넣어 실행하세요.
alter table orders add column if not exists prepaid boolean not null default false;
