-- 2026-12-11 주방: 메뉴별 '음식 나감'
-- Supabase SQL Editor에서 새 쿼리 탭을 열고 이 내용만 붙여 넣어 실행하세요.
alter table order_items add column if not exists served_at timestamptz;
grant update (served_at) on order_items to authenticated;
