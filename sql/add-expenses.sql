-- 지출 기록 추가 (2026-11-28)
-- Supabase SQL Editor에서 한 번 실행하세요. 다시 실행해도 괜찮습니다.
-- 사장님 계정(로그인)만 보고 쓸 수 있고, 손님 화면에서는 접근할 수 없습니다.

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
