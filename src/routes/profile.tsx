import { createFileRoute, useNavigate, Link } from "@tanstack/react-router";
import { Header } from "@/components/site/Header";
import { Footer } from "@/components/site/Footer";
import { useAuth, signOut } from "@/hooks/useAuth";
import { useEffect } from "react";
import { LogOut, ShieldCheck, Wallet, TrendingUp } from "lucide-react";
import { useServerFn } from "@tanstack/react-start";
import { useQuery } from "@tanstack/react-query";
import { getAdminAccess } from "@/lib/admin.functions";
import { toast } from "sonner";
import {
  SUPPORTED_COUNTRIES,
  SUPPORTED_LANGUAGES,
  languageLabel,
  useI18n,
  type Country,
  type Language,
} from "@/lib/i18n";

export const Route = createFileRoute("/profile")({
  head: () => ({
    meta: [
      { title: "Profile — Elite Stocks" },
      { name: "description", content: "Your Elite Stocks account." },
    ],
  }),
  component: ProfilePage,
});

function ProfilePage() {
  const { user, loading } = useAuth();
  const navigate = useNavigate();
  const { t, language, setLanguage, country, currency, setCountry } = useI18n();
  const checkAdmin = useServerFn(getAdminAccess);
  const { data: adminAccess } = useQuery({
    queryKey: ["admin-access", user?.id],
    queryFn: () => checkAdmin(),
    enabled: Boolean(user),
    staleTime: 0,
    refetchOnMount: "always",
  });

  useEffect(() => {
    if (!loading && !user) navigate({ to: "/login" });
  }, [user, loading, navigate]);

  if (loading || !user) return <div className="min-h-screen bg-background" />;

  const name =
    (user.user_metadata?.display_name as string) || user.email?.split("@")[0] || "Trader";
  const chooseLanguage = (value: Language) => {
    void setLanguage(value)
      .then(() => toast.success(t("profile.languageSaved")))
      .catch(() => toast.error(t("profile.languageSaveFailed")));
  };
  const chooseCountry = (value: Country) => {
    void setCountry(value).catch(() => toast.error(t("profile.languageSaveFailed")));
  };

  return (
    <div className="min-h-screen bg-background">
      <Header />
      <div className="mx-auto max-w-[1000px] px-4 py-10 lg:px-6">
        <h1 className="font-display text-4xl font-bold tracking-tight">{t("profile.title")}</h1>
        <p className="mt-1 text-sm text-muted-foreground">{t("profile.subtitle")}</p>

        <div className="mt-8 panel p-6">
          <div className="flex items-center gap-4">
            <div className="flex h-16 w-16 items-center justify-center rounded-full bg-gold/15 text-2xl font-bold text-gold">
              {name.charAt(0).toUpperCase()}
            </div>
            <div>
              <div className="font-display text-xl font-bold">{name}</div>
              <div className="text-sm text-muted-foreground">{user.email}</div>
              <div className="mt-1 inline-flex items-center gap-1 rounded bg-bull/10 px-2 py-0.5 text-[11px] text-bull">
                <ShieldCheck className="h-3 w-3" /> {t("profile.verified")}
              </div>
            </div>
          </div>

          <dl className="mt-8 grid gap-4 sm:grid-cols-2">
            <div className="rounded-md border border-border bg-surface p-4">
              <dt className="text-[11px] uppercase tracking-wider text-muted-foreground">
                {t("profile.userId")}
              </dt>
              <dd className="mt-1 break-all font-mono text-xs">{user.id}</dd>
            </div>
            <div className="rounded-md border border-border bg-surface p-4">
              <dt className="text-[11px] uppercase tracking-wider text-muted-foreground">
                {t("profile.joined")}
              </dt>
              <dd className="mt-1 font-mono text-xs">
                {new Intl.DateTimeFormat(language, { dateStyle: "medium" }).format(
                  new Date(user.created_at),
                )}
              </dd>
            </div>
          </dl>
          <div className="mt-6 rounded-md border border-border bg-surface p-4">
            <label htmlFor="profile-language" className="text-sm font-semibold">
              {t("language.label")}
            </label>
            <p className="mt-1 text-xs text-muted-foreground">{t("profile.languageHelp")}</p>
            <select
              id="profile-language"
              value={language}
              onChange={(event) => chooseLanguage(event.target.value as Language)}
              className="mt-3 w-full max-w-sm rounded-md border border-border bg-background px-3 py-2 text-sm text-foreground"
            >
              {SUPPORTED_LANGUAGES.map((item) => (
                <option key={item} value={item}>
                  {languageLabel(item)}
                </option>
              ))}
            </select>
          </div>
          <div className="mt-4 rounded-md border border-border bg-surface p-4">
            <label htmlFor="profile-country" className="text-sm font-semibold">
              {t("profile.country")}
            </label>
            <p className="mt-1 text-xs text-muted-foreground">{t("profile.countryHelp")}</p>
            <select
              id="profile-country"
              value={country ?? "US"}
              onChange={(event) => chooseCountry(event.target.value as Country)}
              className="mt-3 w-full max-w-sm rounded-md border border-border bg-background px-3 py-2 text-sm text-foreground"
            >
              {SUPPORTED_COUNTRIES.map((item) => (
                <option key={item} value={item}>
                  {item}
                </option>
              ))}
            </select>
            <div className="mt-4 border-t border-border pt-4">
              <div className="text-sm font-semibold">{t("profile.currency")}</div>
              <p className="mt-1 text-xs text-muted-foreground">{t("profile.currencyHelp")}</p>
              <div className="mt-2 font-mono text-sm text-foreground">{currency}</div>
            </div>
          </div>
        </div>

        <div className="mt-6 grid gap-4 sm:grid-cols-3">
          {adminAccess?.isAdmin && (
            <Link to="/admin" className="panel flex items-center gap-3 p-5 hover:border-gold">
              <ShieldCheck className="h-5 w-5 text-gold" />
              <div>
                <div className="font-semibold">{t("profile.admin")}</div>
                <div className="text-xs text-muted-foreground">{t("profile.adminDescription")}</div>
              </div>
            </Link>
          )}
          <Link to="/wallet" className="panel flex items-center gap-3 p-5 hover:border-gold">
            <Wallet className="h-5 w-5 text-gold" />
            <div>
              <div className="font-semibold">{t("nav.wallet")}</div>
              <div className="text-xs text-muted-foreground">{t("profile.walletDescription")}</div>
            </div>
          </Link>
          <Link to="/strategies" className="panel flex items-center gap-3 p-5 hover:border-gold">
            <TrendingUp className="h-5 w-5 text-gold" />
            <div>
              <div className="font-semibold">{t("nav.invest")}</div>
              <div className="text-xs text-muted-foreground">{t("profile.investDescription")}</div>
            </div>
          </Link>
          <button
            onClick={async () => {
              try {
                await signOut();
                await navigate({ to: "/" });
              } catch (error) {
                toast.error(error instanceof Error ? error.message : t("auth.unableSignOut"));
              }
            }}
            className="panel flex items-center gap-3 p-5 text-left hover:border-bear"
          >
            <LogOut className="h-5 w-5 text-bear" />
            <div>
              <div className="font-semibold">{t("nav.signOut")}</div>
              <div className="text-xs text-muted-foreground">{t("profile.signOutDescription")}</div>
            </div>
          </button>
        </div>
      </div>
      <Footer />
    </div>
  );
}
