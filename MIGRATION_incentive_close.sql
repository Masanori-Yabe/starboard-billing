-- ════════════════════════════════════════════════════════════════════
-- RA インセンティブ 段階2：月締めの🔒（2026-12-15）
--   実行場所: Supabase（StarBoard_Visa_Team / 請求システム lwqijtnzaqtltgskhcun）の SQL Editor
--   何度流しても同じ結果になる（IF NOT EXISTS / OR REPLACE / DROP IF EXISTS）。
--
-- HUB で「M月締め」をすると、締めた明細を持つ案件の行がこの表に入る（HUB が service_role で書く）。
-- 🔒 の付いた案件は、ログインした人（authenticated）からは次の3つができなくなる:
--   ① インセンティブの「対象／対象外」を変える（billing_deals.incentive_target）
--   ② 配分を足す・直す・消す（billing_incentive_shares）
--   ③ 案件そのものを削除する
-- 画面でも止めているが、画面を通さない書き込み（古いタブ・別の道具）でも効くよう DB で拒否する。
-- 請求書（入金日・金額）は止めない。2回目の請求や入金はふつうに進む。HUB 側の金額は締めた時点で
-- 固定済みなので、後から直されても支払う額は変わらない（HUB が「ズレ」として管理者に出す）。
--
-- 🔒 を外したいとき（誤って締めた等）は、この SQL Editor で
--   DELETE FROM billing_incentive_locks WHERE deal_id = '...';
-- ただし HUB の締めた金額はそのまま。HUB 側の取り消しは Claude に依頼すること。
-- ════════════════════════════════════════════════════════════════════

-- 1) 🔒 の表
CREATE TABLE IF NOT EXISTS billing_incentive_locks (
  deal_id    uuid PRIMARY KEY REFERENCES billing_deals(id) ON DELETE CASCADE,
  close_ym   text NOT NULL CHECK (close_ym ~ '^20[0-9]{2}-(0[1-9]|1[0-2])$'),
  locked_at  timestamptz NOT NULL DEFAULT now(),
  note       text
);
COMMENT ON TABLE billing_incentive_locks IS 'HUB の月締めで確定した案件。最初に締めた月を持つ。書くのは HUB（service_role）だけ';

-- 2) RLS: ログインした人は読むだけ。書き込みの方針を作らない＝authenticated は書けない
--    （service_role は RLS を通らないので HUB は書ける）
ALTER TABLE billing_incentive_locks ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "authenticated read" ON billing_incentive_locks;
CREATE POLICY "authenticated read" ON billing_incentive_locks
  FOR SELECT TO authenticated USING (true);

-- 3) 番人（トリガー）。画面から来る書き込み（current_user = authenticated / anon）だけを止める。
--    HUB（service_role）と SQL Editor（postgres）は通す。
CREATE OR REPLACE FUNCTION billing_incentive_lock_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  ym text;
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  IF TG_TABLE_NAME = 'billing_deals' THEN
    SELECT close_ym INTO ym FROM billing_incentive_locks WHERE deal_id = OLD.id;
    IF ym IS NOT NULL THEN
      IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'HUB の %締めで確定済みの案件は削除できません', ym;
      END IF;
      IF NEW.incentive_target IS DISTINCT FROM OLD.incentive_target THEN
        RAISE EXCEPTION 'HUB の %締めで確定済みのため、インセンティブの対象は変更できません', ym;
      END IF;
    END IF;
    RETURN COALESCE(NEW, OLD);
  END IF;

  -- billing_incentive_shares（INSERT / UPDATE / DELETE）。UPDATE で案件を付け替える場合は両方を見る
  SELECT close_ym INTO ym FROM billing_incentive_locks
   WHERE deal_id IN (
     CASE WHEN TG_OP = 'INSERT' THEN NEW.deal_id ELSE OLD.deal_id END,
     CASE WHEN TG_OP = 'UPDATE' THEN NEW.deal_id ELSE NULL END)
   LIMIT 1;
  IF ym IS NOT NULL THEN
    RAISE EXCEPTION 'HUB の %締めで確定済みのため、インセンティブの配分は変更できません', ym;
  END IF;
  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS billing_deals_incentive_lock ON billing_deals;
CREATE TRIGGER billing_deals_incentive_lock
  BEFORE UPDATE OR DELETE ON billing_deals
  FOR EACH ROW EXECUTE FUNCTION billing_incentive_lock_guard();

DROP TRIGGER IF EXISTS billing_incentive_shares_lock ON billing_incentive_shares;
CREATE TRIGGER billing_incentive_shares_lock
  BEFORE INSERT OR UPDATE OR DELETE ON billing_incentive_shares
  FOR EACH ROW EXECUTE FUNCTION billing_incentive_lock_guard();

-- 確認（Success のあと、次の2つが出れば完了。まだ締めていないので表は0行）
SELECT 'billing_incentive_locks' AS 表, COUNT(*) AS 行数 FROM billing_incentive_locks
UNION ALL
SELECT 'トリガー ' || tgname, 1 FROM pg_trigger
 WHERE tgname IN ('billing_deals_incentive_lock', 'billing_incentive_shares_lock');
