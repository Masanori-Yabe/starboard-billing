-- ════════════════════════════════════════════════════════════════════
-- MIGRATION_incentive_close.sql の検査（2026-12-15）。何も残らない。
--   MIGRATION_incentive_close.sql を流した「あと」に、同じ SQL Editor で流す。
--
-- 🚨 最後にわざとエラーを出して、検査で書いたものを全部取り消している。
--    結果は赤いエラーの文面に出る。「検査結果 6/6 OK」なら成功。
-- 中身: 対象の案件を1件選んで仮の🔒を付け、画面から来る人（authenticated）になりすまして
--       ①対象の変更 ②配分の追加 ③配分の削除 ④案件の削除 ⑤🔒表への書き込み が拒否されること、
--       ⑥🔒の無い案件はふつうに保存できること を確かめる。
-- ════════════════════════════════════════════════════════════════════
DO $$
DECLARE
  d_locked uuid;
  d_free   uuid;
  mem      text;
  res      text := '';
  okn      int := 0;
BEGIN
  SELECT id INTO d_locked FROM billing_deals
   WHERE incentive_target = '対象'
     AND id NOT IN (SELECT deal_id FROM billing_incentive_locks)
   ORDER BY created_at LIMIT 1;
  SELECT id INTO d_free FROM billing_deals
   WHERE id NOT IN (SELECT deal_id FROM billing_incentive_locks)
     AND id IS DISTINCT FROM d_locked
   ORDER BY created_at LIMIT 1;
  SELECT name INTO mem FROM billing_incentive_members ORDER BY sort_order LIMIT 1;
  IF d_locked IS NULL OR d_free IS NULL THEN
    RAISE EXCEPTION '検査できません（対象の案件が見つからない）';
  END IF;
  INSERT INTO billing_incentive_locks(deal_id, close_ym, note) VALUES (d_locked, '2000-01', 'TEST');

  EXECUTE 'SET LOCAL ROLE authenticated';

  BEGIN
    UPDATE billing_deals SET incentive_target = '対象外' WHERE id = d_locked;
    res := res || ' ①対象の変更=通ってしまった✗';
  EXCEPTION WHEN OTHERS THEN okn := okn + 1; res := res || ' ①対象の変更=拒否✓';
  END;
  BEGIN
    INSERT INTO billing_incentive_shares(deal_id, member, share_pct) VALUES (d_locked, mem, 1);
    res := res || ' ②配分の追加=通ってしまった✗';
  EXCEPTION WHEN OTHERS THEN okn := okn + 1; res := res || ' ②配分の追加=拒否✓';
  END;
  BEGIN
    DELETE FROM billing_incentive_shares WHERE deal_id = d_locked;
    IF FOUND THEN res := res || ' ③配分の削除=通ってしまった✗';
    ELSE res := res || ' ③配分の削除=配分が無く検査できず△'; END IF;
  EXCEPTION WHEN OTHERS THEN okn := okn + 1; res := res || ' ③配分の削除=拒否✓';
  END;
  BEGIN
    DELETE FROM billing_deals WHERE id = d_locked;
    res := res || ' ④案件の削除=通ってしまった✗';
  EXCEPTION WHEN OTHERS THEN okn := okn + 1; res := res || ' ④案件の削除=拒否✓';
  END;
  BEGIN
    INSERT INTO billing_incentive_locks(deal_id, close_ym) VALUES (d_free, '2000-01');
    res := res || ' ⑤🔒表への書き込み=通ってしまった✗';
  EXCEPTION WHEN OTHERS THEN okn := okn + 1; res := res || ' ⑤🔒表への書き込み=拒否✓';
  END;
  BEGIN
    UPDATE billing_deals SET memo = memo WHERE id = d_free;
    okn := okn + 1; res := res || ' ⑥🔒の無い案件の保存=通る✓';
  EXCEPTION WHEN OTHERS THEN res := res || ' ⑥🔒の無い案件の保存=止められた✗（' || SQLERRM || '）';
  END;

  RAISE EXCEPTION '検査結果 %/6 OK —%（この赤いエラーは検査の書き込みを取り消すためのものです）', okn, res;
END $$;
