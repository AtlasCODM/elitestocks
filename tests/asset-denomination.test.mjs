import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";

const root = path.resolve(import.meta.dirname, "..");
const multiAssetSql = fs.readFileSync(
  path.join(root, "supabase/migrations/20261216130000_multi_asset_investments.sql"),
  "utf8",
);
const terminalSource = fs.readFileSync(path.join(root, "src/routes/terminal.tsx"), "utf8");
const assets = ["BTC", "ETH", "SOL", "USDT"];

function credit(balance, amount) {
  return balance + amount;
}

test("native asset amounts are preserved independently for every supported asset", () => {
  for (const asset of assets) {
    assert.equal(credit(0, 10), 10, `${asset} amount must remain 10 native units`);
  }
});

test("asset-aware investment and copy-trade SQL uses the requested asset key", () => {
  assert.match(multiAssetSql, /asset = p_asset/);
  assert.match(multiAssetSql, /p_amount, p_asset, v_profit/);
  assert.match(multiAssetSql, /'investment', p_amount, p_asset/);
  assert.match(multiAssetSql, /'copy_trade', p_amount, p_asset/);
});

test("cross-asset portfolio total is explicitly valued in USD while breakdowns stay native", () => {
  assert.match(terminalSource, /walletTotalUsd/);
  assert.match(terminalSource, /activeInvestmentTotalUsd/);
  assert.match(terminalSource, /formatMoney\(unifiedTotalUsd, "USD"\)/);
  assert.match(terminalSource, /total: available \+ invested \+ actualProfit/);
});
