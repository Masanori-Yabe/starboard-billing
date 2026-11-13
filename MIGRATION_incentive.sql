-- ─────────────────────────────────────────────────────────────
-- RA インセンティブ（2026-11-12）
--
-- 何のためか:
--   RA は「自分が獲得した案件」の入金に対して 3% を受け取る。
--   どの案件が対象か・誰が何%ずつかは、成約を登録する**この画面**で決める
--   （HUB 側に欄を作っても埋まらない — 経路のときと同じ理由）。
--   計算と本人への表示は HUB が行う（毎朝の同期で読み取る）。
--
-- 決めたこと（矢部様 2026-11-12）:
--   ・対象チェックの既定は「未判定」。人が「対象／対象外」を押すまで空のまま
--   ・分母は請求書の「紹介料（この回の分）」＝ billing_invoices.amount_planned（税抜）
--     行政書士費用・航空券・家具家電・支度金・出張旅費・登録支援費は入れない
--   ・発生は請求書が「入金済」になった日の月。2回払いなら前受金・残額で2回
--   ・配分は入力者が毎回決める（合計100%）。料率は人ごと（いまは全員3%）
--   ・選べる人は 矢部・大野・牧野
--
-- 安全性: 新しい表2つと列1つを足すだけ。既存の行は一切書き換えない。
--         画面は列が無くても動くように書いてある（未判定として扱う）。
-- ─────────────────────────────────────────────────────────────

-- 1) 受け取る人と料率
CREATE TABLE IF NOT EXISTS billing_incentive_members (
  name          text PRIMARY KEY,                 -- 画面に出す名前（選択肢）
  rate_pct      numeric(5,2) NOT NULL DEFAULT 3,  -- 料率（%）
  hub_username  text,                             -- HUB の users.username（本人だけに見せる照合に使う）
  active        boolean NOT NULL DEFAULT true,
  sort_order    integer NOT NULL DEFAULT 0,
  created_at    timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE  billing_incentive_members IS 'RA インセンティブを受け取る人と料率。行を足せば選択肢に出る';
COMMENT ON COLUMN billing_incentive_members.hub_username IS 'HUB の users.username。空だと HUB で「本人の画面」が出ない（管理者には出る）';

INSERT INTO billing_incentive_members (name, rate_pct, hub_username, sort_order) VALUES
  ('矢部', 3, 'yabe', 1),
  ('大野', 3, 'ohno', 2),
  ('牧野', 3, NULL,   3)   -- 2027-01 入社予定。HUB のアカウントができたら username を入れる
ON CONFLICT (name) DO NOTHING;

-- 2) 案件ごとの「対象か」
ALTER TABLE billing_deals ADD COLUMN IF NOT EXISTS incentive_target text;
ALTER TABLE billing_deals DROP CONSTRAINT IF EXISTS billing_deals_incentive_target_chk;
ALTER TABLE billing_deals ADD CONSTRAINT billing_deals_incentive_target_chk
  CHECK (incentive_target IS NULL OR incentive_target IN ('対象','対象外'));
COMMENT ON COLUMN billing_deals.incentive_target IS 'NULL=未判定 / 対象 / 対象外。既定は未判定で、人が押すまで空';

-- 3) 案件ごとの配分（複数名で分け合う）
CREATE TABLE IF NOT EXISTS billing_incentive_shares (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  deal_id     uuid NOT NULL REFERENCES billing_deals(id) ON DELETE CASCADE,
  member      text NOT NULL REFERENCES billing_incentive_members(name),
  share_pct   numeric(5,2) NOT NULL CHECK (share_pct > 0 AND share_pct <= 100),
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (deal_id, member)
);
CREATE INDEX IF NOT EXISTS billing_incentive_shares_deal_idx ON billing_incentive_shares(deal_id);
COMMENT ON TABLE billing_incentive_shares IS '案件×人の配分（%）。1案件の合計は100%（画面で確かめる）';

-- 4) RLS（既存の表と同じ: ログインした人だけ読み書きできる）
ALTER TABLE billing_incentive_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE billing_incentive_shares  ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "authenticated all" ON billing_incentive_members;
DROP POLICY IF EXISTS "authenticated all" ON billing_incentive_shares;
CREATE POLICY "authenticated all" ON billing_incentive_members
  FOR ALL TO authenticated USING (true) WITH CHECK (true);
CREATE POLICY "authenticated all" ON billing_incentive_shares
  FOR ALL TO authenticated USING (true) WITH CHECK (true);

-- 確認用（実行後に流すと、3名と列が見えます）
-- SELECT * FROM billing_incentive_members ORDER BY sort_order;
-- SELECT column_name FROM information_schema.columns
--  WHERE table_name = 'billing_deals' AND column_name = 'incentive_target';
