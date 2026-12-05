-- 주문 수정 · 취소 기능 추가 (2026-12-02)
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
