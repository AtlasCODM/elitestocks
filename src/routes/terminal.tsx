import { createFileRoute, Link, useNavigate } from "@tanstack/react-router";
import { Header } from "@/components/site/Header";
import { Footer } from "@/components/site/Footer";
import { useAuth } from "@/hooks/useAuth";
import { useServerFn } from "@tanstack/react-start";
import { useQuery } from "@tanstack/react-query";
import { getWalletState } from "@/lib/wallet.functions";
import { tenantQueryKey } from "@/integrations/supabase/workspace";
import { useI18n } from "@/lib/i18n";
import {
  Loader2,
  RefreshCw,
  WalletCards,
  TrendingUp,
  CircleDollarSign,
  Activity,
} from "lucide-react";
import { useEffect } from "react";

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
  status: string;
  summary?: { principal?: number; actualCreditedProfit?: number } | null;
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
  const { t, formatMoney, formatDate, language } = useI18n();
  const fetchState = useServerFn(getWalletState);
  const query = useQuery({
    queryKey: tenantQueryKey("wallet-state", user?.id),
    queryFn: () => fetchState(),
    enabled: Boolean(user),
    refetchInterval: 15000,
  });
  useEffect(() => {
    if (!loading && !user) navigate({ to: "/login" });
  }, [loading, user, navigate]);
  if (loading || !user) return <div className="min-h-screen bg-background" />;

  const data = query.data as WalletState | undefined;
  const positions = [...(data?.investments ?? []), ...(data?.copyTrades ?? [])];
  const active = positions.filter((position) => position.status === "active");
  const availableBalance = data?.wallets.find((wallet) => wallet.asset === "USDT");
  const available = Number(availableBalance?.balance ?? 0);
  const invested = active.reduce(
    (sum, position) => sum + Number(position.summary?.principal ?? position.amount),
    0,
  );
  const actualProfit = active.reduce(
    (sum, position) => sum + Number(position.summary?.actualCreditedProfit ?? 0),
    0,
  );
  const currentInvestmentValue = invested + actualProfit;
  const totalValue = available + currentInvestmentValue;
  const profitPercent = invested > 0 ? (actualProfit / invested) * 100 : 0;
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
                value={formatMoney(totalValue)}
                icon={CircleDollarSign}
                primary
              />
              <Metric
                label={t("dashboard.availableBalance")}
                value={formatMoney(available)}
                icon={WalletCards}
              />
              <Metric
                label={t("dashboard.currentValue")}
                value={formatMoney(currentInvestmentValue)}
                icon={TrendingUp}
              />
              <Metric
                label={t("dashboard.activeInvestments")}
                value={String(active.length)}
                icon={Activity}
              />
            </section>
            <section className="mt-4 grid gap-4 lg:grid-cols-[1.35fr_0.65fr]">
              <div className="panel p-6">
                <div className="flex flex-wrap items-start justify-between gap-4">
                  <div>
                    <h2 className="font-display text-xl font-bold">{t("dashboard.performance")}</h2>
                    <p className="mt-1 text-xs text-muted-foreground">
                      {t("dashboard.performanceNote")}
                    </p>
                  </div>
                  <div className="text-right">
                    <div
                      className={`font-mono text-2xl font-bold ${actualProfit >= 0 ? "text-bull" : "text-bear"}`}
                    >
                      {formatMoney(actualProfit)}
                    </div>
                    <div className="text-xs text-muted-foreground">
                      {t("dashboard.profitLoss")} ·{" "}
                      {profitPercent.toLocaleString(language, { maximumFractionDigits: 2 })}%
                    </div>
                  </div>
                </div>
                <div className="mt-8 flex min-h-44 flex-col items-center justify-center rounded-lg border border-dashed border-border bg-surface/40 px-6 text-center">
                  <Activity className="h-8 w-8 text-muted-foreground/60" />
                  <p className="mt-3 text-sm text-muted-foreground">
                    {t("dashboard.performanceUnavailable")}
                  </p>
                  <p className="mt-1 text-xs text-muted-foreground/70">
                    {t("dashboard.performanceNote")}
                  </p>
                </div>
              </div>
              <div className="panel p-6">
                <h2 className="font-display text-xl font-bold">{t("dashboard.invested")}</h2>
                <div className="mt-5 space-y-4">
                  <Breakdown
                    label={t("dashboard.invested")}
                    value={invested}
                    total={Math.max(invested, currentInvestmentValue)}
                  />
                  <Breakdown
                    label={t("dashboard.profitLoss")}
                    value={actualProfit}
                    total={Math.max(invested, currentInvestmentValue)}
                    positive={actualProfit >= 0}
                  />
                  <div className="border-t border-border pt-4">
                    <div className="text-xs text-muted-foreground">
                      {t("dashboard.profitLossPercent")}
                    </div>
                    <div className="mt-1 font-mono text-xl font-semibold">
                      {profitPercent.toLocaleString(language, { maximumFractionDigits: 2 })}%
                    </div>
                  </div>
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
                    {active.length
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
              {active.length === 0 ? (
                <div className="mt-6 rounded-lg border border-dashed border-border p-8 text-center text-sm text-muted-foreground">
                  {t("dashboard.noInvestments")}
                </div>
              ) : (
                <div className="mt-6 grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
                  {active.map((position) => (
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
                        {formatMoney(Number(position.summary?.principal ?? position.amount))}
                      </div>
                      <div className="mt-1 text-xs text-muted-foreground">
                        {t("dashboard.invested")}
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
function Breakdown({
  label,
  value,
  total,
  positive = true,
}: {
  label: string;
  value: number;
  total: number;
  positive?: boolean;
}) {
  return (
    <div>
      <div className="flex justify-between text-xs">
        <span className="text-muted-foreground">{label}</span>
        <span className={positive ? "text-bull" : "text-bear"}>
          {value.toLocaleString(undefined, { maximumFractionDigits: 2 })} USDT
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
