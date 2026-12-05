-- 메뉴를 불러오지 못할 때 실행하는 권한 보완 SQL (schema.sql을 이미 실행한 경우)
grant usage on schema public to anon, authenticated;
grant select on menus to anon, authenticated;
grant update (sold_out) on menus to authenticated;
grant select, update on orders to authenticated;
grant select on order_items to authenticated;
grant select, update on calls to authenticated;
