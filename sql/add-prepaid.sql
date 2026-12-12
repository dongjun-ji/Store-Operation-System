-- 2026-12-12 선결제 표시: 주문할 때 미리 계산한 주문
-- Supabase SQL Editor에서 새 쿼리 탭을 열고 이 내용만 붙여 넣어 실행하세요.
alter table orders add column if not exists prepaid boolean not null default false;
