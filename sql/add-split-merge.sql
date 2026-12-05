-- 분할 좌석 · 자리 이동(합석) 기능 추가 (2026-12-02)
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
