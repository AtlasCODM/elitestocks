import { createContext, useContext, useEffect, useMemo, useState } from "react";
import { ensureSupabaseClient } from "@/integrations/supabase/client";
import { useAuth } from "@/hooks/useAuth";

export const SUPPORTED_LANGUAGES = ["en", "de", "es", "pt", "zh-CN"] as const;
export type Language = (typeof SUPPORTED_LANGUAGES)[number];
export const SUPPORTED_COUNTRIES = ["US", "DE", "ES", "PT", "BR", "CN", "FR", "GB"] as const;
export type Country = (typeof SUPPORTED_COUNTRIES)[number];
export type DisplayCurrency = "USD" | "EUR" | "BRL" | "CNY" | "GBP";

const LANGUAGE_STORAGE_KEY = "elitestocks.language";
const COUNTRY_STORAGE_KEY = "elitestocks.country";

type Dictionary = Record<string, string>;

const english: Dictionary = {
  "language.label": "Language",
  "language.en": "English",
  "language.de": "German",
  "language.es": "Spanish",
  "language.pt": "Portuguese",
  "language.zh-CN": "Simplified Chinese",
  "profile.country": "Country",
  "profile.countryHelp": "Your country suggests a language until you choose one explicitly.",
  "profile.currency": "Display currency",
  "profile.currencyHelp":
    "This is your regional display preference. Crypto balances and positions remain in their recorded asset; no unverified conversion is applied.",
  "nav.dashboard": "Dashboard",
  "nav.wallet": "Wallet",
  "nav.invest": "Invest",
  "nav.copyTrading": "Copy Trading",
  "nav.investments": "Investments",
  "nav.history": "History",
  "nav.profile": "Profile",
  "nav.admin": "Admin",
  "nav.signIn": "Sign in",
  "nav.openAccount": "Open account",
  "nav.signOut": "Sign out",
  "nav.toggleMenu": "Toggle menu",
  "dashboard.eyebrow": "PORTFOLIO OVERVIEW",
  "dashboard.title": "Your portfolio, clearly presented",
  "dashboard.subtitle":
    "A live view of balances and positions recorded in your Elite Stocks account.",
  "dashboard.totalValue": "Total portfolio value",
  "dashboard.availableBalance": "Available wallet balance",
  "dashboard.invested": "Invested principal",
  "dashboard.currentValue": "Current investment value",
  "dashboard.profitLoss": "Actual profit / loss",
  "dashboard.profitLossPercent": "Profit / loss percentage",
  "dashboard.assetSeparated": "Shown by asset",
  "dashboard.activeInvestments": "Active investments",
  "dashboard.refreshing": "Refreshing from your account…",
  "dashboard.lastUpdated": "Last updated",
  "dashboard.noInvestments": "No active investments",
  "dashboard.noInvestmentsDescription":
    "Your available wallet balance is shown separately. Start an investment when you are ready.",
  "dashboard.performance": "Performance over time",
  "dashboard.performanceUnavailable":
    "Historical portfolio snapshots are not available for this account yet.",
  "dashboard.performanceNote": "No artificial history or market movement is shown.",
  "dashboard.performanceDeterministic":
    "Live deterministic projection from each position's persisted terms.",
  "dashboard.currentAccruedProfit": "Current accrued projection",
  "dashboard.fullTermProjection": "Full-term projection",
  "dashboard.actualCreditedProfit": "Actual credited profit",
  "dashboard.viewInvestments": "View investments",
  "dashboard.openWallet": "Open wallet",
  "dashboard.dataUnavailable":
    "Portfolio data is temporarily unavailable. Your balances have not been replaced with zero values.",
  "common.retry": "Retry",
  "common.loading": "Loading…",
  "common.unavailable": "Unavailable",
  "common.actual": "Actual",
  "common.projected": "Projected",
  "common.active": "Active",
  "common.matured": "Matured",
  "common.cancelled": "Cancelled",
  "profile.title": "Profile",
  "profile.subtitle": "Account details and preferences.",
  "profile.verified": "Verified account",
  "profile.userId": "User ID",
  "profile.joined": "Joined",
  "profile.admin": "Admin dashboard",
  "profile.adminDescription": "Manage platform activity",
  "profile.walletDescription": "Deposit and withdraw",
  "profile.investDescription": "Strategy plans",
  "profile.signOutDescription": "End your session",
  "profile.languageHelp":
    "Choose the language used throughout the application. This preference is saved to your account.",
  "profile.languageSaved": "Language preference saved",
  "profile.languageSaveFailed":
    "Language changed for this session, but could not be saved to your account.",
  "error.pageNotFound": "Page not found",
  "error.pageNotFoundDescription": "The page you're looking for doesn't exist.",
  "error.returnHome": "Return home",
  "error.somethingWrong": "Something went wrong",
  "error.retry": "Retry",
  "auth.unableSignOut": "Unable to sign out.",
  "status.pending": "Pending",
  "status.processing": "Processing",
  "status.confirmed": "Confirmed",
  "status.successful": "Successful",
  "status.completed": "Completed",
  "status.failed": "Failed",
  "status.cancelled": "Cancelled",
};

const translations: Record<Language, Dictionary> = {
  en: english,
  de: {
    ...english,
    "language.label": "Sprache",
    "language.en": "Englisch",
    "language.de": "Deutsch",
    "language.es": "Spanisch",
    "language.pt": "Portugiesisch",
    "language.zh-CN": "Vereinfachtes Chinesisch",
    "nav.dashboard": "Übersicht",
    "nav.wallet": "Wallet",
    "nav.invest": "Investieren",
    "nav.copyTrading": "Copy-Trading",
    "nav.investments": "Investitionen",
    "nav.history": "Verlauf",
    "nav.profile": "Profil",
    "nav.admin": "Administration",
    "nav.signIn": "Anmelden",
    "nav.openAccount": "Konto eröffnen",
    "nav.signOut": "Abmelden",
    "nav.toggleMenu": "Menü öffnen",
    "dashboard.eyebrow": "PORTFOLIO-ÜBERSICHT",
    "dashboard.title": "Ihr Portfolio auf einen Blick",
    "dashboard.subtitle":
      "Eine aktuelle Ansicht der in Ihrem Elite-Stocks-Konto erfassten Guthaben und Positionen.",
    "dashboard.totalValue": "Gesamtwert des Portfolios",
    "dashboard.availableBalance": "Verfügbares Wallet-Guthaben",
    "dashboard.invested": "Investiertes Kapital",
    "dashboard.currentValue": "Aktueller Anlagewert",
    "dashboard.profitLoss": "Tatsächlicher Gewinn / Verlust",
    "dashboard.profitLossPercent": "Gewinn-/Verlustquote",
    "dashboard.assetSeparated": "Nach Vermögenswert angezeigt",
    "dashboard.activeInvestments": "Aktive Investitionen",
    "dashboard.refreshing": "Kontodaten werden aktualisiert…",
    "dashboard.lastUpdated": "Zuletzt aktualisiert",
    "dashboard.noInvestments": "Keine aktiven Investitionen",
    "dashboard.noInvestmentsDescription":
      "Ihr verfügbares Wallet-Guthaben wird separat angezeigt. Starten Sie eine Investition, wenn Sie bereit sind.",
    "dashboard.performance": "Entwicklung im Zeitverlauf",
    "dashboard.performanceUnavailable":
      "Historische Portfolio-Snapshots sind für dieses Konto noch nicht verfügbar.",
    "dashboard.performanceNote":
      "Es werden keine künstlichen historischen Werte oder Marktbewegungen angezeigt.",
    "dashboard.performanceDeterministic":
      "Live-deterministische Projektion aus den gespeicherten Positionsdaten.",
    "dashboard.currentAccruedProfit": "Aktuell aufgelaufene Prognose",
    "dashboard.fullTermProjection": "Prognose für die gesamte Laufzeit",
    "dashboard.actualCreditedProfit": "Tatsächlich gutgeschriebener Gewinn",
    "dashboard.viewInvestments": "Investitionen ansehen",
    "dashboard.openWallet": "Wallet öffnen",
    "dashboard.dataUnavailable":
      "Portfoliodaten sind vorübergehend nicht verfügbar. Ihre Guthaben wurden nicht durch Nullwerte ersetzt.",
    "common.retry": "Erneut versuchen",
    "common.loading": "Wird geladen…",
    "common.unavailable": "Nicht verfügbar",
    "common.actual": "Tatsächlich",
    "common.projected": "Prognose",
    "common.active": "Aktiv",
    "common.matured": "Fällig",
    "common.cancelled": "Storniert",
    "profile.title": "Profil",
    "profile.subtitle": "Kontodaten und Einstellungen.",
    "profile.verified": "Verifiziertes Konto",
    "profile.userId": "Benutzer-ID",
    "profile.joined": "Beigetreten",
    "profile.admin": "Admin-Dashboard",
    "profile.adminDescription": "Plattformaktivitäten verwalten",
    "profile.walletDescription": "Einzahlen und auszahlen",
    "profile.investDescription": "Strategiepläne",
    "profile.signOutDescription": "Sitzung beenden",
    "profile.languageHelp":
      "Wählen Sie die Sprache für die gesamte Anwendung. Diese Einstellung wird in Ihrem Konto gespeichert.",
    "profile.country": "Land",
    "profile.countryHelp":
      "Ihr Land schlägt eine Sprache vor, bis Sie ausdrücklich eine auswählen.",
    "profile.currency": "Anzeigewährung",
    "profile.currencyHelp":
      "Regionale Anzeigeeinstellung. Kryptoguthaben bleiben in ihrem erfassten Vermögenswert.",
    "profile.languageSaved": "Spracheinstellung gespeichert",
    "profile.languageSaveFailed":
      "Die Sprache wurde für diese Sitzung geändert, konnte aber nicht im Konto gespeichert werden.",
    "error.pageNotFound": "Seite nicht gefunden",
    "error.pageNotFoundDescription": "Die gesuchte Seite existiert nicht.",
    "error.returnHome": "Zur Startseite",
    "error.somethingWrong": "Etwas ist schiefgelaufen",
    "error.retry": "Erneut versuchen",
    "auth.unableSignOut": "Abmelden nicht möglich.",
    "status.pending": "Ausstehend",
    "status.processing": "In Bearbeitung",
    "status.confirmed": "Bestätigt",
    "status.successful": "Erfolgreich",
    "status.completed": "Abgeschlossen",
    "status.failed": "Fehlgeschlagen",
    "status.cancelled": "Storniert",
  },
  es: {
    ...english,
    "language.label": "Idioma",
    "language.en": "Inglés",
    "language.de": "Alemán",
    "language.es": "Español",
    "language.pt": "Portugués",
    "language.zh-CN": "Chino simplificado",
    "nav.dashboard": "Panel",
    "nav.invest": "Invertir",
    "nav.copyTrading": "Copy trading",
    "nav.investments": "Inversiones",
    "nav.history": "Historial",
    "nav.profile": "Perfil",
    "nav.admin": "Administración",
    "nav.signIn": "Iniciar sesión",
    "nav.openAccount": "Abrir cuenta",
    "nav.signOut": "Cerrar sesión",
    "nav.toggleMenu": "Alternar menú",
    "dashboard.eyebrow": "RESUMEN DE CARTERA",
    "dashboard.title": "Tu cartera, claramente presentada",
    "dashboard.subtitle":
      "Una vista actualizada de los saldos y posiciones registrados en tu cuenta de Elite Stocks.",
    "dashboard.totalValue": "Valor total de la cartera",
    "dashboard.availableBalance": "Saldo disponible del wallet",
    "dashboard.invested": "Capital invertido",
    "dashboard.currentValue": "Valor actual de las inversiones",
    "dashboard.profitLoss": "Ganancia / pérdida real",
    "dashboard.profitLossPercent": "Porcentaje de ganancia / pérdida",
    "dashboard.assetSeparated": "Mostrado por activo",
    "dashboard.activeInvestments": "Inversiones activas",
    "dashboard.refreshing": "Actualizando desde tu cuenta…",
    "dashboard.lastUpdated": "Última actualización",
    "dashboard.noInvestments": "No hay inversiones activas",
    "dashboard.noInvestmentsDescription":
      "Tu saldo disponible se muestra por separado. Inicia una inversión cuando estés listo.",
    "dashboard.performance": "Rendimiento a lo largo del tiempo",
    "dashboard.performanceUnavailable":
      "Aún no hay históricos de cartera disponibles para esta cuenta.",
    "dashboard.performanceNote":
      "No se muestran históricos ni movimientos de mercado artificiales.",
    "dashboard.performanceDeterministic":
      "Proyección determinista en vivo basada en los términos guardados.",
    "dashboard.currentAccruedProfit": "Proyección acumulada actual",
    "dashboard.fullTermProjection": "Proyección del plazo completo",
    "dashboard.actualCreditedProfit": "Ganancia acreditada real",
    "dashboard.viewInvestments": "Ver inversiones",
    "dashboard.openWallet": "Abrir wallet",
    "dashboard.dataUnavailable":
      "Los datos de la cartera no están disponibles temporalmente. No se han sustituido tus saldos por ceros.",
    "common.retry": "Reintentar",
    "common.loading": "Cargando…",
    "common.unavailable": "No disponible",
    "common.actual": "Real",
    "common.projected": "Proyectado",
    "common.active": "Activa",
    "common.matured": "Vencida",
    "common.cancelled": "Cancelada",
    "profile.title": "Perfil",
    "profile.subtitle": "Datos y preferencias de la cuenta.",
    "profile.verified": "Cuenta verificada",
    "profile.userId": "ID de usuario",
    "profile.joined": "Registro",
    "profile.admin": "Panel de administración",
    "profile.adminDescription": "Gestionar la actividad de la plataforma",
    "profile.walletDescription": "Depositar y retirar",
    "profile.investDescription": "Planes de estrategia",
    "profile.signOutDescription": "Finalizar sesión",
    "profile.languageHelp":
      "Elige el idioma de toda la aplicación. Esta preferencia se guarda en tu cuenta.",
    "profile.country": "País",
    "profile.countryHelp": "Tu país sugiere un idioma hasta que elijas uno explícitamente.",
    "profile.currency": "Moneda de visualización",
    "profile.currencyHelp":
      "Preferencia regional. Los saldos cripto permanecen en su activo registrado.",
    "profile.languageSaved": "Preferencia de idioma guardada",
    "profile.languageSaveFailed":
      "El idioma cambió en esta sesión, pero no se pudo guardar en tu cuenta.",
    "error.pageNotFound": "Página no encontrada",
    "error.pageNotFoundDescription": "La página que buscas no existe.",
    "error.returnHome": "Volver al inicio",
    "error.somethingWrong": "Algo salió mal",
    "error.retry": "Reintentar",
    "auth.unableSignOut": "No se pudo cerrar la sesión.",
    "status.pending": "Pendiente",
    "status.processing": "En proceso",
    "status.confirmed": "Confirmado",
    "status.successful": "Correcto",
    "status.completed": "Completado",
    "status.failed": "Fallido",
    "status.cancelled": "Cancelado",
  },
  pt: {
    ...english,
    "language.label": "Idioma",
    "language.en": "Inglês",
    "language.de": "Alemão",
    "language.es": "Espanhol",
    "language.pt": "Português",
    "language.zh-CN": "Chinês simplificado",
    "nav.dashboard": "Painel",
    "nav.invest": "Investir",
    "nav.copyTrading": "Copy trading",
    "nav.investments": "Investimentos",
    "nav.history": "Histórico",
    "nav.profile": "Perfil",
    "nav.admin": "Administração",
    "nav.signIn": "Entrar",
    "nav.openAccount": "Abrir conta",
    "nav.signOut": "Sair",
    "nav.toggleMenu": "Alternar menu",
    "dashboard.eyebrow": "VISÃO GERAL DA CARTEIRA",
    "dashboard.title": "Sua carteira, apresentada com clareza",
    "dashboard.subtitle":
      "Uma visão atualizada dos saldos e posições registrados na sua conta Elite Stocks.",
    "dashboard.totalValue": "Valor total da carteira",
    "dashboard.availableBalance": "Saldo disponível na carteira",
    "dashboard.invested": "Capital investido",
    "dashboard.currentValue": "Valor atual dos investimentos",
    "dashboard.profitLoss": "Lucro / perda real",
    "dashboard.profitLossPercent": "Percentual de lucro / perda",
    "dashboard.assetSeparated": "Exibido por ativo",
    "dashboard.activeInvestments": "Investimentos ativos",
    "dashboard.refreshing": "Atualizando sua conta…",
    "dashboard.lastUpdated": "Última atualização",
    "dashboard.noInvestments": "Nenhum investimento ativo",
    "dashboard.noInvestmentsDescription":
      "Seu saldo disponível é mostrado separadamente. Inicie um investimento quando estiver pronto.",
    "dashboard.performance": "Desempenho ao longo do tempo",
    "dashboard.performanceUnavailable":
      "Ainda não há históricos de carteira disponíveis para esta conta.",
    "dashboard.performanceNote": "Nenhum histórico ou movimento de mercado artificial é exibido.",
    "dashboard.performanceDeterministic":
      "Projeção determinística ao vivo baseada nos termos salvos.",
    "dashboard.currentAccruedProfit": "Projeção acumulada atual",
    "dashboard.fullTermProjection": "Projeção do prazo completo",
    "dashboard.actualCreditedProfit": "Lucro efetivamente creditado",
    "dashboard.viewInvestments": "Ver investimentos",
    "dashboard.openWallet": "Abrir carteira",
    "dashboard.dataUnavailable":
      "Os dados da carteira estão temporariamente indisponíveis. Seus saldos não foram substituídos por zeros.",
    "common.retry": "Tentar novamente",
    "common.loading": "Carregando…",
    "common.unavailable": "Indisponível",
    "common.actual": "Real",
    "common.projected": "Projetado",
    "common.active": "Ativo",
    "common.matured": "Vencido",
    "common.cancelled": "Cancelado",
    "profile.title": "Perfil",
    "profile.subtitle": "Dados e preferências da conta.",
    "profile.verified": "Conta verificada",
    "profile.userId": "ID do usuário",
    "profile.joined": "Cadastro",
    "profile.admin": "Painel administrativo",
    "profile.adminDescription": "Gerenciar atividade da plataforma",
    "profile.walletDescription": "Depositar e sacar",
    "profile.investDescription": "Planos de estratégia",
    "profile.signOutDescription": "Encerrar sessão",
    "profile.languageHelp":
      "Escolha o idioma usado em toda a aplicação. Esta preferência será salva na sua conta.",
    "profile.country": "País",
    "profile.countryHelp": "Seu país sugere um idioma até que você escolha um explicitamente.",
    "profile.currency": "Moeda de exibição",
    "profile.currencyHelp":
      "Preferência regional. Os saldos cripto permanecem no ativo registrado.",
    "profile.languageSaved": "Preferência de idioma salva",
    "profile.languageSaveFailed":
      "O idioma mudou nesta sessão, mas não pôde ser salvo na sua conta.",
    "error.pageNotFound": "Página não encontrada",
    "error.pageNotFoundDescription": "A página que você procura não existe.",
    "error.returnHome": "Voltar ao início",
    "error.somethingWrong": "Algo deu errado",
    "error.retry": "Tentar novamente",
    "auth.unableSignOut": "Não foi possível sair.",
    "status.pending": "Pendente",
    "status.processing": "Processando",
    "status.confirmed": "Confirmado",
    "status.successful": "Concluído",
    "status.completed": "Finalizado",
    "status.failed": "Falhou",
    "status.cancelled": "Cancelado",
  },
  "zh-CN": {
    ...english,
    "language.label": "语言",
    "language.en": "英语",
    "language.de": "德语",
    "language.es": "西班牙语",
    "language.pt": "葡萄牙语",
    "language.zh-CN": "简体中文",
    "nav.dashboard": "仪表盘",
    "nav.invest": "投资",
    "nav.copyTrading": "跟单交易",
    "nav.investments": "投资组合",
    "nav.history": "历史记录",
    "nav.profile": "个人资料",
    "nav.admin": "管理后台",
    "nav.signIn": "登录",
    "nav.openAccount": "开设账户",
    "nav.signOut": "退出登录",
    "nav.toggleMenu": "切换菜单",
    "dashboard.eyebrow": "投资组合概览",
    "dashboard.title": "清晰了解您的投资组合",
    "dashboard.subtitle": "查看 Elite Stocks 账户中记录的余额和持仓的最新情况。",
    "dashboard.totalValue": "投资组合总价值",
    "dashboard.availableBalance": "钱包可用余额",
    "dashboard.invested": "已投资本金",
    "dashboard.currentValue": "当前投资价值",
    "dashboard.profitLoss": "实际盈亏",
    "dashboard.profitLossPercent": "盈亏百分比",
    "dashboard.assetSeparated": "按资产分别显示",
    "dashboard.activeInvestments": "活跃投资",
    "dashboard.refreshing": "正在更新账户数据…",
    "dashboard.lastUpdated": "最后更新",
    "dashboard.noInvestments": "暂无活跃投资",
    "dashboard.noInvestmentsDescription": "可用钱包余额会单独显示。准备好后即可开始投资。",
    "dashboard.performance": "历史表现",
    "dashboard.performanceUnavailable": "此账户暂时没有可用的历史投资组合快照。",
    "dashboard.performanceNote": "不会显示虚构的历史数据或市场波动。",
    "dashboard.performanceDeterministic": "根据每个持仓已保存条款实时计算的确定性预测。",
    "dashboard.currentAccruedProfit": "当前累计预测收益",
    "dashboard.fullTermProjection": "完整期限预测",
    "dashboard.actualCreditedProfit": "实际入账收益",
    "dashboard.viewInvestments": "查看投资",
    "dashboard.openWallet": "打开钱包",
    "dashboard.dataUnavailable": "投资组合数据暂时不可用。您的余额没有被替换为零值。",
    "common.retry": "重试",
    "common.loading": "加载中…",
    "common.unavailable": "不可用",
    "common.actual": "实际",
    "common.projected": "预计",
    "common.active": "活跃",
    "common.matured": "已到期",
    "common.cancelled": "已取消",
    "profile.title": "个人资料",
    "profile.subtitle": "账户详情和偏好设置。",
    "profile.verified": "已验证账户",
    "profile.userId": "用户 ID",
    "profile.joined": "注册时间",
    "profile.admin": "管理后台",
    "profile.adminDescription": "管理平台活动",
    "profile.walletDescription": "存款和取款",
    "profile.investDescription": "策略计划",
    "profile.signOutDescription": "结束会话",
    "profile.languageHelp": "选择整个应用使用的语言。此偏好将保存到您的账户。",
    "profile.country": "国家/地区",
    "profile.countryHelp": "在您明确选择语言之前，国家/地区会提供语言建议。",
    "profile.currency": "显示货币",
    "profile.currencyHelp": "区域显示偏好。加密资产余额仍以记录的资产显示。",
    "profile.languageSaved": "语言偏好已保存",
    "profile.languageSaveFailed": "本次会话已切换语言，但无法保存到您的账户。",
    "error.pageNotFound": "页面未找到",
    "error.pageNotFoundDescription": "您访问的页面不存在。",
    "error.returnHome": "返回首页",
    "error.somethingWrong": "出现错误",
    "error.retry": "重试",
    "auth.unableSignOut": "无法退出登录。",
    "status.pending": "待处理",
    "status.processing": "处理中",
    "status.confirmed": "已确认",
    "status.successful": "成功",
    "status.completed": "已完成",
    "status.failed": "失败",
    "status.cancelled": "已取消",
  },
};

function normalizeLanguage(value: unknown): Language | null {
  if (typeof value !== "string") return null;
  if (SUPPORTED_LANGUAGES.includes(value as Language)) return value as Language;
  const lower = value.toLowerCase();
  if (lower.startsWith("de")) return "de";
  if (lower.startsWith("es")) return "es";
  if (lower.startsWith("pt")) return "pt";
  if (lower.startsWith("zh")) return "zh-CN";
  if (lower.startsWith("en")) return "en";
  return null;
}

function browserLanguage(): Language {
  if (typeof navigator === "undefined") return "en";
  return normalizeLanguage(navigator.language) ?? "en";
}

function normalizeCountry(value: unknown): Country | null {
  return typeof value === "string" && SUPPORTED_COUNTRIES.includes(value as Country)
    ? (value as Country)
    : null;
}

function countryLanguage(country: Country | null): Language | null {
  if (country === "DE") return "de";
  if (country === "ES") return "es";
  if (country === "PT" || country === "BR") return "pt";
  if (country === "CN") return "zh-CN";
  return country ? "en" : null;
}

function countryCurrency(country: Country | null): DisplayCurrency {
  if (country === "DE" || country === "ES" || country === "PT" || country === "FR") return "EUR";
  if (country === "BR") return "BRL";
  if (country === "CN") return "CNY";
  if (country === "GB") return "GBP";
  return "USD";
}

function initialLanguage(user: ReturnType<typeof useAuth>["user"]): Language {
  return (
    (user?.user_metadata?.language_source === "country"
      ? null
      : normalizeLanguage(user?.user_metadata?.language)) ??
    countryLanguage(normalizeCountry(user?.user_metadata?.country)) ??
    normalizeLanguage(
      typeof window === "undefined" ? null : window.localStorage.getItem(LANGUAGE_STORAGE_KEY),
    ) ??
    browserLanguage()
  );
}

type I18nContextValue = {
  language: Language;
  setLanguage: (language: Language) => Promise<void>;
  country: Country | null;
  currency: DisplayCurrency;
  setCountry: (country: Country) => Promise<void>;
  t: (key: string) => string;
  formatMoney: (value: number, currency?: string) => string;
  formatDate: (value: string | Date) => string;
};
const I18nContext = createContext<I18nContextValue | null>(null);

export function I18nProvider({ children }: { children: React.ReactNode }) {
  const { user } = useAuth();
  const [language, setLanguageState] = useState<Language>(() => initialLanguage(user));
  const [country, setCountryState] = useState<Country | null>(() =>
    normalizeCountry(user?.user_metadata?.country),
  );

  useEffect(() => {
    const preferred = initialLanguage(user);
    setCountryState(normalizeCountry(user?.user_metadata?.country));
    if (preferred) setLanguageState(preferred);
  }, [
    user?.id,
    user?.user_metadata?.language,
    user?.user_metadata?.language_source,
    user?.user_metadata?.country,
  ]);

  useEffect(() => {
    document.documentElement.lang = language;
    document.title = "Elite Stocks";
    try {
      window.localStorage.setItem(LANGUAGE_STORAGE_KEY, language);
    } catch {
      /* storage may be blocked */
    }
  }, [language]);

  const value = useMemo<I18nContextValue>(
    () => ({
      language,
      setLanguage: async (next) => {
        setLanguageState(next);
        try {
          window.localStorage.setItem(LANGUAGE_STORAGE_KEY, next);
        } catch {
          /* best effort */
        }
        if (user) {
          const client = await ensureSupabaseClient();
          const { error } = await client.auth.updateUser({
            data: { language: next, language_source: "explicit" },
          });
          if (error) throw error;
        }
      },
      country,
      currency: countryCurrency(country),
      setCountry: async (next) => {
        setCountryState(next);
        try {
          window.localStorage.setItem(COUNTRY_STORAGE_KEY, next);
        } catch {
          /* best effort */
        }
        const suggested = countryLanguage(next);
        const hasExplicitLanguage =
          Boolean(user?.user_metadata?.language) &&
          user?.user_metadata?.language_source !== "country";
        if (suggested && !hasExplicitLanguage) {
          setLanguageState(suggested);
          try {
            window.localStorage.setItem(LANGUAGE_STORAGE_KEY, suggested);
          } catch {
            /* best effort */
          }
        }
        if (user) {
          const client = await ensureSupabaseClient();
          const data =
            hasExplicitLanguage || !suggested
              ? { country: next }
              : { country: next, language: suggested, language_source: "country" };
          const { error } = await client.auth.updateUser({ data });
          if (error) throw error;
        }
      },
      t: (key) => translations[language][key] ?? english[key] ?? key,
      formatMoney: (value, currency = "USDT") =>
        new Intl.NumberFormat(language, {
          minimumFractionDigits: 2,
          maximumFractionDigits: 2,
        }).format(value) + ` ${currency}`,
      formatDate: (value) =>
        new Intl.DateTimeFormat(language, { dateStyle: "medium", timeStyle: "short" }).format(
          new Date(value),
        ),
    }),
    [country, language, user],
  );

  return <I18nContext.Provider value={value}>{children}</I18nContext.Provider>;
}

export function useI18n() {
  const context = useContext(I18nContext);
  if (!context) throw new Error("useI18n must be used inside I18nProvider");
  return context;
}

export function languageLabel(language: Language) {
  return translations[language][`language.${language}`] ?? language;
}
