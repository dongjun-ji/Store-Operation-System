-- 매출전표(하루 마감 기록) 추가 (2026-12-02)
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
