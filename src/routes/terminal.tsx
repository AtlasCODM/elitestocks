import { createFileRoute, Link, useNavigate } from "@tanstack/react-router";
import { Header } from "@/components/site/Header";
import { Footer } from "@/components/site/Footer";
import { useAuth } from "@/hooks/useAuth";
import { useServerFn } from "@tanstack/react-start";
import { useQuery } from "@tanstack/react-query";
import { getWalletState } from "@/lib/wallet.functions";
import { tenantQueryKey } from "@/integrations/supabase/workspace";
import { getActiveWorkspaceId } from "@/integrations/supabase/workspace";
import { ensureSupabaseClient } from "@/integrations/supabase/client";
import { useI18n } from "@/lib/i18n";
import { ASSETS } from "@/lib/platform";
import { ASSETS as MARKET_ASSETS } from "@/lib/market-data";
import { summarizePosition, type PositionSummary } from "@/lib/investment-engine";
import {
  Loader2,
  RefreshCw,
  WalletCards,
  TrendingUp,
  CircleDollarSign,
  Activity,
} from "lucide-react";
import { useEffect, useState } from "react";

export const Route = createFileRoute("/terminal")({
  head: () => ({
    meta: [
      { title: "Portfolio Dashboard — Elite Stocks" },
      {
        name: "description",
        content: "Live portfolio overview from your persisted account records.",
      },
    ],
  }),
  component: TerminalPage,
});

type Position = {
  id: string;
  amount: number | string;
  asset: string;
  profit_pct: number | string;
  duration_days: number;
  created_at: string;
  matures_at: string;
  completed_at?: string | null;
  status: string;
  calculation_interval?: "hourly" | "daily" | null;
  credited_profit?: number | string | null;
  performance_status?: string | null;
  summary?: PositionSummary | null;
};
type WalletState = {
  serverNow: string;
  wallets: { asset: string; balance: number | string }[];
  investments: Position[];
  copyTrades: Position[];
};

function TerminalPage() {
  const { user, loading } = useAuth();
  const navigate = useNavigate();
  const { t, formatMoney, formatDate } = useI18n();
  const [clientNow, setClientNow] = useState(() => Date.now());
  const [clockAnchor, setClockAnchor] = useState<{ serverMs: number; receivedAt: number } | null>(
    null,
  );
  const fetchState = useServerFn(getWalletState);
  const query = useQuery({
    queryKey: tenantQueryKey("wallet-state", user?.id),
    queryFn: () => fetchState(),
    enabled: Boolean(user),
    refetchInterval: 15000,
  });
  useEffect(() => {
    if (!user) return;
    let channel: ReturnType<Awaited<ReturnType<typeof ensureSupabaseClient>>["channel"]> | null =
      null;
    let cancelled = false;
    void ensureSupabaseClient().then((client) => {
      if (cancelled) return;
      const workspaceId = getActiveWorkspaceId();
      channel = client
        .channel(`portfolio-${workspaceId}-${user.id}`)
        .on(
          "postgres_changes",
          {
            event: "*",
            schema: "public",
            table: "wallets",
            filter: `workspace_id=eq.${workspaceId}`,
          },
          () => void query.refetch(),
        )
        .on(
          "postgres_changes",
          {
            event: "*",
            schema: "public",
            table: "investments",
            filter: `workspace_id=eq.${workspaceId}`,
          },
          () => void query.refetch(),
        )
        .on(
          "postgres_changes",
          {
            event: "*",
            schema: "public",
            table: "copy_trades",
            filter: `workspace_id=eq.${workspaceId}`,
          },
          () => void query.refetch(),
        )
        .on(
          "postgres_changes",
          {
            event: "*",
            schema: "public",
            table: "transactions",
            filter: `workspace_id=eq.${workspaceId}`,
          },
          () => void query.refetch(),
        )
        .subscribe();
    });
    return () => {
      cancelled = true;
      if (channel)
        void ensureSupabaseClient().then((client) => void client.removeChannel(channel!));
    };
  }, [query.refetch, user]);
  useEffect(() => {
    const timer = window.setInterval(() => setClientNow(Date.now()), 1000);
    return () => window.clearInterval(timer);
  }, []);
  useEffect(() => {
    if (!query.data?.serverNow) return;
    const serverMs = Date.parse(query.data.serverNow);
    if (Number.isFinite(serverMs)) setClockAnchor({ serverMs, receivedAt: Date.now() });
  }, [query.data?.serverNow]);
  useEffect(() => {
    if (!loading && !user) navigate({ to: "/login" });
  }, [loading, user, navigate]);
  if (loading || !user) return <div className="min-h-screen bg-background" />;

  const data = query.data as WalletState | undefined;
  const positions = [...(data?.investments ?? []), ...(data?.copyTrades ?? [])];
  const projectionNow = clockAnchor
    ? clockAnchor.serverMs + (clientNow - clockAnchor.receivedAt)
    : clientNow;
  const livePositions = positions.map((position) => ({
    ...position,
    summary: summarizePosition(position, new Date(projectionNow).toISOString()),
  }));
  const liveActive = livePositions.filter((position) => position.status === "active");
  const usdPrice = (asset: string) =>
    MARKET_ASSETS.find((marketAsset) => marketAsset.symbol === asset)?.price ?? 0;
  const walletTotalUsd = (data?.wallets ?? []).reduce(
    (sum, wallet) => sum + Number(wallet.balance ?? 0) * usdPrice(wallet.asset),
    0,
  );
  const activeInvestmentTotalUsd = liveActive.reduce(
    (sum, position) =>
      sum +
      (Number(position.summary?.principal ?? position.amount) +
        Number(position.summary?.accumulatedProjectedProfit ?? 0)) *
        usdPrice(position.asset),
    0,
  );
  const unifiedTotalUsd = walletTotalUsd + activeInvestmentTotalUsd;
  const assetRows = ASSETS.map((asset) => {
    const available = Number(data?.wallets.find((wallet) => wallet.asset === asset)?.balance ?? 0);
    const positions = liveActive.filter((position) => position.asset === asset);
    const invested = positions.reduce(
      (sum, position) => sum + Number(position.summary?.principal ?? position.amount),
      0,
    );
    const actualProfit = positions.reduce(
      (sum, position) => sum + Number(position.summary?.accumulatedProjectedProfit ?? 0),
      0,
    );
    const projectedProfit = positions.reduce(
      (sum, position) => sum + Number(position.summary?.projectedProfit ?? 0),
      0,
    );
    const actualCreditedProfit = positions.reduce(
      (sum, position) => sum + Number(position.summary?.actualCreditedProfit ?? 0),
      0,
    );
    return {
      asset,
      available,
      invested,
      actualProfit,
      projectedProfit,
      actualCreditedProfit,
      total: available + invested + actualProfit,
      positions,
    };
  }).filter((row) => row.available !== 0 || row.invested !== 0 || row.actualProfit !== 0);
  const hasData = Boolean(data) && !query.isError;

  return (
    <div className="min-h-screen bg-background">
      <Header />
      <main className="mx-auto max-w-[1400px] px-4 py-8 lg:px-6">
        <div className="flex flex-wrap items-end justify-between gap-5">
          <div>
            <div className="text-xs uppercase tracking-[0.2em] text-gold">
              {t("dashboard.eyebrow")}
            </div>
            <h1 className="mt-2 max-w-3xl font-display text-4xl font-bold tracking-tight md:text-6xl">
              {t("dashboard.title")}
            </h1>
            <p className="mt-3 max-w-2xl text-sm text-muted-foreground">
              {t("dashboard.subtitle")}
            </p>
          </div>
          <div className="flex items-center gap-2 text-xs text-muted-foreground">
            {query.isFetching && (
              <>
                <Loader2 className="h-3.5 w-3.5 animate-spin" /> {t("dashboard.refreshing")}
              </>
            )}
            {data && !query.isFetching && (
              <>
                {t("dashboard.lastUpdated")} {formatDate(data.serverNow)}
              </>
            )}
          </div>
        </div>
        {query.isError ? (
          <div className="mt-8 flex flex-wrap items-center justify-between gap-4 rounded-xl border border-amber-500/30 bg-amber-500/5 p-6 text-sm text-muted-foreground">
            <span>{t("dashboard.dataUnavailable")}</span>
            <button
              onClick={() => void query.refetch()}
              className="inline-flex items-center gap-2 rounded-md border border-border px-3 py-2 text-xs font-semibold text-foreground"
            >
              <RefreshCw className="h-3.5 w-3.5" /> {t("common.retry")}
            </button>
          </div>
        ) : query.isLoading ? (
          <div className="mt-12 flex items-center justify-center text-sm text-muted-foreground">
            <Loader2 className="mr-2 h-4 w-4 animate-spin" /> {t("common.loading")}
          </div>
        ) : (
          <>
            <section className="mt-8 grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
              <Metric
                label={t("dashboard.totalValue")}
                value={formatMoney(unifiedTotalUsd, "USD")}
                icon={CircleDollarSign}
                primary
              />
              <Metric
                label={t("dashboard.activeInvestments")}
                value={String(liveActive.length)}
                icon={Activity}
              />
            </section>
            <section className="mt-4 grid gap-4 lg:grid-cols-[1.35fr_0.65fr]">
              <div className="panel p-6">
                <div className="flex flex-wrap items-start justify-between gap-4">
                  <div>
                    <h2 className="font-display text-xl font-bold">{t("dashboard.performance")}</h2>
                    <p className="mt-1 text-xs text-muted-foreground">
                      {t("dashboard.performanceDeterministic")}
                    </p>
                  </div>
                  <div className="text-right">
                    <div className="font-mono text-2xl font-bold text-gold">
                      {assetRows.length === 1
                        ? formatMoney(assetRows[0].actualProfit, assetRows[0].asset)
                        : t("dashboard.assetSeparated")}
                    </div>
                    <div className="text-xs text-muted-foreground">
                      {t("dashboard.currentAccruedProfit")}
                    </div>
                  </div>
                </div>
                <div className="mt-6 space-y-3">
                  {assetRows.length === 0 ? (
                    <div className="rounded-lg border border-dashed border-border bg-surface/40 p-6 text-center text-sm text-muted-foreground">
                      {t("dashboard.noInvestments")}
                    </div>
                  ) : (
                    assetRows.map((row) => (
                      <div
                        key={row.asset}
                        className="rounded-lg border border-border bg-surface/40 p-4"
                      >
                        <div className="flex items-center justify-between">
                          <span className="font-mono text-sm font-semibold">{row.asset}</span>
                          <span className="text-xs text-muted-foreground">
                            {t("dashboard.assetSeparated")}
                          </span>
                        </div>
                        <div className="mt-3 grid gap-3 sm:grid-cols-3">
                          <ProjectionMetric
                            label={t("dashboard.currentAccruedProfit")}
                            value={formatMoney(row.actualProfit, row.asset)}
                          />
                          <ProjectionMetric
                            label={t("dashboard.fullTermProjection")}
                            value={formatMoney(row.projectedProfit, row.asset)}
                          />
                          <ProjectionMetric
                            label={t("dashboard.actualCreditedProfit")}
                            value={formatMoney(row.actualCreditedProfit, row.asset)}
                          />
                        </div>
                      </div>
                    ))
                  )}
                </div>
              </div>
              <div className="panel p-6">
                <h2 className="font-display text-xl font-bold">{t("dashboard.invested")}</h2>
                <div className="mt-5 space-y-4">
                  {assetRows.length === 0 ? (
                    <div className="text-sm text-muted-foreground">
                      {t("dashboard.noInvestments")}
                    </div>
                  ) : (
                    assetRows.map((row) => (
                      <div key={row.asset} className="border-b border-border pb-3 last:border-0">
                        <div className="text-xs font-semibold text-foreground">{row.asset}</div>
                        <Breakdown
                          label={t("dashboard.invested")}
                          value={row.invested}
                          total={Math.max(row.invested, row.invested + row.actualProfit)}
                          currency={row.asset}
                        />
                        <Breakdown
                          label={t("dashboard.profitLoss")}
                          value={row.actualProfit}
                          total={Math.max(row.invested, row.invested + row.actualProfit)}
                          positive={row.actualProfit >= 0}
                          currency={row.asset}
                        />
                      </div>
                    ))
                  )}
                </div>
              </div>
            </section>
            <section className="mt-4 panel p-6">
              <div className="flex flex-wrap items-center justify-between gap-3">
                <div>
                  <h2 className="font-display text-xl font-bold">
                    {t("dashboard.activeInvestments")}
                  </h2>
                  <p className="mt-1 text-xs text-muted-foreground">
                    {liveActive.length
                      ? t("dashboard.currentValue")
                      : t("dashboard.noInvestmentsDescription")}
                  </p>
                </div>
                <div className="flex gap-2">
                  <Link
                    to="/investments"
                    className="rounded-md border border-border px-3 py-2 text-xs font-semibold hover:border-gold"
                  >
                    {t("dashboard.viewInvestments")}
                  </Link>
                  <Link
                    to="/wallet"
                    className="rounded-md bg-gold px-3 py-2 text-xs font-semibold text-primary-foreground"
                  >
                    {t("dashboard.openWallet")}
                  </Link>
                </div>
              </div>
              {liveActive.length === 0 ? (
                <div className="mt-6 rounded-lg border border-dashed border-border p-8 text-center text-sm text-muted-foreground">
                  {t("dashboard.noInvestments")}
                </div>
              ) : (
                <div className="mt-6 grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
                  {liveActive.map((position) => (
                    <div
                      key={position.id}
                      className="rounded-lg border border-border bg-surface p-4"
                    >
                      <div className="flex items-center justify-between">
                        <span className="text-xs uppercase tracking-wider text-muted-foreground">
                          {t("common.active")}
                        </span>
                        <span className="h-2 w-2 rounded-full bg-bull" />
                      </div>
                      <div className="mt-4 font-mono text-lg font-semibold">
                        {formatMoney(
                          Number(position.summary?.principal ?? position.amount) +
                            Number(position.summary?.accumulatedProjectedProfit ?? 0),
                          position.asset,
                        )}
                      </div>
                      <div className="mt-1 text-xs text-muted-foreground">
                        {t("dashboard.currentValue")}
                      </div>
                    </div>
                  ))}
                </div>
              )}
            </section>
          </>
        )}
      </main>
      <Footer />
    </div>
  );
}
function Metric({
  label,
  value,
  icon: Icon,
  primary = false,
}: {
  label: string;
  value: string;
  icon: typeof CircleDollarSign;
  primary?: boolean;
}) {
  return (
    <div className={`panel p-5 ${primary ? "border-gold/50 gold-glow" : ""}`}>
      <div className="flex items-center justify-between">
        <span className="text-[11px] uppercase tracking-wider text-muted-foreground">{label}</span>
        <Icon className="h-4 w-4 text-gold" />
      </div>
      <div className={`mt-3 font-mono text-2xl font-bold ${primary ? "text-gold" : ""}`}>
        {value}
      </div>
    </div>
  );
}
function ProjectionMetric({ label, value }: { label: string; value: string }) {
  return (
    <div>
      <div className="text-[11px] text-muted-foreground">{label}</div>
      <div className="mt-1 font-mono text-sm font-semibold text-foreground">{value}</div>
    </div>
  );
}

function Breakdown({
  label,
  value,
  total,
  positive = true,
  currency,
}: {
  label: string;
  value: number;
  total: number;
  positive?: boolean;
  currency: string;
}) {
  return (
    <div>
      <div className="flex justify-between text-xs">
        <span className="text-muted-foreground">{label}</span>
        <span className={positive ? "text-bull" : "text-bear"}>
          {value.toLocaleString(undefined, { maximumFractionDigits: 2 })} {currency}
        </span>
      </div>
      <div className="mt-2 h-2 overflow-hidden rounded-full bg-surface-2">
        <div
          className={`h-full rounded-full ${positive ? "bg-gold" : "bg-bear"}`}
          style={{ width: `${Math.min(100, total > 0 ? Math.abs(value / total) * 100 : 0)}%` }}
        />
      </div>
    </div>
  );
}
