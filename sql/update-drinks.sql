-- 음료수 분리 (2026-11-25): '음료수(콜라/사이다/식혜 선택)' → 콜라·사이다·식혜 각각의 메뉴로
-- 이미 schema.sql을 실행한 DB에서 SQL Editor로 한 번 실행하세요. 기존 주문 기록은 그대로 남습니다.
update menus set name='콜라', description=null, options=null, style='--cn:#c62f2f', sort=2 where id='d2';
insert into menus (id, section, sort, name, price, icon, style) values
  ('d6', 2, 3, '사이다', 2000, 'can', '--cn:#2e8b57'),
  ('d7', 2, 4, '식혜',   2000, 'can', '--cn:#c9a46a')
on conflict (id) do update set section=excluded.section, sort=excluded.sort, name=excluded.name,
  price=excluded.price, icon=excluded.icon, style=excluded.style, options=null, description=null;
-- 술은 별도 분류(3)로
update menus set section=3, sort=1 where id='d3';
update menus set section=3, sort=2 where id='d4';
update menus set section=3, sort=3 where id='d5';
