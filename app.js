const CONFIG = window.JFA_CONFIG || {};
const API_URL = String(CONFIG.supabaseUrl || "").replace(/\/+$/, "");
const API_KEY = CONFIG.supabaseAnonKey || "";
const CONFIGURED = Boolean(API_URL && API_KEY);
const app = document.querySelector("#app");
const SESSION_KEY = "jfa.auth.session.v1";

const icons = {
  home: '<path d="m3 10 9-7 9 7v10a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z"/>',
  wallet: '<rect x="3" y="5" width="18" height="15" rx="2"/><path d="M3 9h18M16 14h2"/>',
  payments: '<path d="M4 7h15a2 2 0 0 1 2 2v9H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h13"/><path d="M16 13h5"/>',
  shopping: '<path d="M5 8h14l-1.2 12H6.2zM9 8a3 3 0 0 1 6 0"/>',
  profile: '<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0 1 16 0"/>',
  send: '<path d="M5 12h14M13 5l7 7-7 7"/>',
  receive: '<path d="M19 12H5m6 7-7-7 7-7"/>',
  deposit: '<path d="M12 15V3m-5 5 5-5 5 5M4 15v5h16v-5"/>',
  withdraw: '<path d="M12 3v12m5-5-5 5-5-5M4 17v4h16v-4"/>',
  exchange: '<path d="m16 3 4 4-4 4M4 7h16M8 21l-4-4 4-4m12 4H4"/>',
  shop: '<path d="M3 4h2l2.4 11.4a2 2 0 0 0 2 1.6h8.8a2 2 0 0 0 1.9-1.4L22 9H6"/><circle cx="10" cy="21" r="1"/><circle cx="18" cy="21" r="1"/>',
  transactions: '<path d="M4 7h15l-3-3m4 13H5l3 3M5 7v4m14 2v4"/>',
  bell: '<path d="M18 8a6 6 0 0 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9m-8 12h4"/>',
  lock: '<rect x="4" y="10" width="16" height="11" rx="2"/><path d="M8 10V7a4 4 0 0 1 8 0v3m-4 5v2"/>',
  arrow: '<path d="M5 12h14m-6-6 6 6-6 6"/>',
  receipt: '<path d="M6 3h12v18l-3-2-3 2-3-2-3 2zM9 8h6m-6 4h6"/>',
  sparkle: '<path d="m12 3 1.6 5.4L19 10l-5.4 1.6L12 17l-1.6-5.4L5 10l5.4-1.6zM19 16l.8 2.2L22 19l-2.2.8L19 22l-.8-2.2L16 19l2.2-.8z"/>',
};
const icon = (name) => `<svg viewBox="0 0 24 24" aria-hidden="true">${icons[name] || icons.sparkle}</svg>`;
const navItems = [
  ["Home", "home"], ["Wallet", "wallet"], ["Payments", "payments"], ["Shopping", "shopping"], ["Profile", "profile"],
];
let currentPage = "Home";
let authMode = "login";
let authChannel = "email";
let working = false;
let session = loadSession();
let profile = null;
let wallets = [];
let transactions = [];

function loadSession() {
  try { return JSON.parse(localStorage.getItem(SESSION_KEY) || "null"); }
  catch { return null; }
}
function saveSession(value) {
  session = value;
  if (value) localStorage.setItem(SESSION_KEY, JSON.stringify(value));
  else localStorage.removeItem(SESSION_KEY);
}
function escapeHtml(value) {
  return String(value ?? "").replace(/[&<>"']/g, (char) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  })[char]);
}
function initials(value) {
  return String(value || "JFA").trim().split(/[\s@._-]+/).filter(Boolean).slice(0, 2).map((part) => part[0].toUpperCase()).join("");
}
function formatMoney(value, currency) {
  if (value === null || value === undefined || value === "") return "—";
  return new Intl.NumberFormat(undefined, { style: "currency", currency, minimumFractionDigits: 2 }).format(Number(value));
}
function transferAttemptStorageKey() {
  return `jfa.wallet.transfer.attempt.v1:${session?.user?.id || "unknown"}`;
}
function readTransferAttempt() {
  try { return JSON.parse(sessionStorage.getItem(transferAttemptStorageKey()) || "null"); }
  catch { return null; }
}
function baseHeaders(accessToken = session?.access_token) {
  return { apikey: API_KEY, "Content-Type": "application/json", ...(accessToken ? { Authorization: `Bearer ${accessToken}` } : {}) };
}
async function api(path, { method = "GET", body, token = session?.access_token, headers = {} } = {}) {
  if (!CONFIGURED) throw new Error("Connect a Supabase project in config.js to enable account features.");
  const response = await fetch(`${API_URL}${path}`, {
    method, headers: { ...baseHeaders(token), ...headers }, ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
  });
  const result = response.status === 204 ? null : await response.json().catch(() => null);
  if (!response.ok) {
    const error = new Error(result?.msg || result?.message || result?.error_description || result?.error || "Request could not be completed.");
    error.status = response.status;
    throw error;
  }
  return result;
}
async function authRequest(path, body) {
  return api(`/auth/v1/${path}`, { method: "POST", body, token: null });
}
async function refreshSession() {
  if (!session?.refresh_token) return false;
  try {
    const refreshed = await authRequest("token?grant_type=refresh_token", { refresh_token: session.refresh_token });
    saveSession(refreshed);
    return true;
  } catch {
    saveSession(null);
    return false;
  }
}
async function getAuthed(path, options = {}) {
  try { return await api(path, options); }
  catch (error) {
    if (error.message.toLowerCase().includes("jwt") && await refreshSession()) return api(path, options);
    throw error;
  }
}
function toast(message, error = false) {
  document.querySelector(".toast")?.remove();
  const el = document.createElement("div");
  el.className = `toast${error ? " error" : ""}`;
  el.textContent = message;
  document.body.append(el);
  setTimeout(() => el.remove(), 4200);
}
function button(label, action, style = "button-secondary", extra = "") {
  return `<button class="button ${style}" data-action="${escapeHtml(action)}" ${extra}>${label}</button>`;
}
function brand() {
  return `<div class="brand"><div class="brand-mark">JFA</div><div><div class="brand-name">JFA WALLET</div><div class="brand-caption">Move with confidence</div></div></div>`;
}
function navMarkup(className) {
  return `<nav class="${className}" aria-label="Main navigation">${navItems.map(([name, key]) => `
    <button class="nav-item ${currentPage === name ? "active" : ""}" data-page="${name}" aria-current="${currentPage === name ? "page" : "false"}">
      <span class="nav-icon">${icon(key)}</span><span>${name}</span>
    </button>`).join("")}</nav>`;
}
function authMarkup() {
  const isSignup = authMode === "signup";
  const isRecovery = authMode === "recovery";
  const isVerify = authMode === "verify";
  const isReset = authMode === "reset";
  const heading = isRecovery ? "Reset your password" : isSignup ? "Create your account" : "Welcome back";
  const copy = isRecovery ? "We’ll send a secure reset link if the account exists." : isSignup ? "A more considered way to move your money." : "Sign in to your JFA WALLET account.";
  const contactLabel = authChannel === "email" ? "Email address" : "Phone number";
  const contactType = authChannel === "email" ? "email" : "tel";
  const contactPlaceholder = authChannel === "email" ? "you@example.com" : "+258 84 000 0000";
  app.innerHTML = `<main class="auth-wrap"><section class="auth-card" aria-labelledby="auth-heading">
    ${brand()}
    <div class="eyebrow">Private. Thoughtful. Yours.</div><h1 id="auth-heading">${heading}</h1><p class="auth-copy">${copy}</p>
    ${!CONFIGURED ? `<div class="notice" style="margin:0 0 17px">${icon("lock")} Supabase setup required. Configure the project URL and publishable key to enable sign-in.</div>` : ""}
    ${!isRecovery ? `<div class="auth-tabs" role="tablist" aria-label="Sign-in method">
      <button class="auth-tab ${authChannel === "email" ? "active" : ""}" data-channel="email" role="tab" aria-selected="${authChannel === "email"}">Email</button>
      <button class="auth-tab ${authChannel === "phone" ? "active" : ""}" data-channel="phone" role="tab" aria-selected="${authChannel === "phone"}">Phone</button>
    </div>` : ""}
    <div class="alert" id="auth-alert" role="status"></div>
    <form class="form-grid" id="auth-form">
      ${!isRecovery && !isReset ? `<div class="field"><label for="contact">${contactLabel}</label><input id="contact" name="contact" type="${contactType}" autocomplete="${authChannel === "email" ? "email" : "tel"}" placeholder="${contactPlaceholder}" required></div>` : ""}
      ${isVerify ? `<div class="field"><label for="otp">Verification code</label><input id="otp" name="otp" inputmode="numeric" autocomplete="one-time-code" required></div>` : ""}
      ${isSignup ? `<div class="field"><label for="display-name">Full name</label><input id="display-name" name="displayName" autocomplete="name" required></div>` : ""}
      ${!isRecovery && authMode !== "verify" ? `<div class="field"><label for="password">Password</label><input id="password" name="password" type="password" autocomplete="${isSignup ? "new-password" : "current-password"}" minlength="8" required></div>` : ""}
      ${isReset ? `<div class="field"><label for="new-password">New password</label><input id="new-password" name="newPassword" type="password" minlength="8" required></div>` : ""}
      ${isRecovery ? `<div class="field"><label for="contact">${contactLabel}</label><input id="contact" name="contact" type="${contactType}" autocomplete="${authChannel === "email" ? "email" : "tel"}" required></div>` : ""}
      <button class="button button-primary" type="submit">${isRecovery ? "Send reset link" : isSignup ? "Create account" : authMode === "verify" ? "Verify account" : authMode === "reset" ? "Save new password" : "Sign in"} ${icon("arrow")}</button>
    </form>
    ${!isSignup && !isRecovery && authMode === "login" ? `<p class="auth-footer"><button class="inline-link" data-auth-mode="recovery">Forgot your password?</button></p>` : ""}
    ${authMode === "login" || isSignup ? `<p class="auth-footer">${isSignup ? "Already have an account?" : "New to JFA WALLET?"} <button class="inline-link" data-auth-mode="${isSignup ? "login" : "signup"}">${isSignup ? "Sign in" : "Create an account"}</button></p>` : ""}
    <p class="auth-footer">Your credentials are sent directly to your configured Supabase project. JFA WALLET never stores your password.</p>
  </section></main>`;
}
function navShell(content) {
  const accountLabel = profile?.display_name || session?.user?.email || session?.user?.phone || "Your account";
  return `<div class="app-shell">
    <aside class="sidebar">${brand()}<div class="nav-label">Workspace</div>${navMarkup("nav-list")}
      <div class="sidebar-bottom"><div class="security-note"><strong>${icon("lock")} Secure by design</strong><p>Account actions are protected by your verified sign-in and Supabase policies.</p></div>
        <div class="profile-mini"><div class="avatar">${escapeHtml(initials(accountLabel))}</div><div><div class="profile-mini-name">${escapeHtml(accountLabel)}</div><div class="profile-mini-caption">${escapeHtml(profile?.account_type || "Personal account")}</div></div></div>
      </div>
    </aside>
    <main class="main"><header class="topbar"><div class="mobile-brand"><div class="brand-mark">JFA</div><div class="brand-name">JFA WALLET</div></div>
      <div class="breadcrumbs">Workspace&nbsp; / &nbsp;<span>${escapeHtml(currentPage)}</span></div>
      <div class="top-actions"><span class="backend-state"><i class="status-dot"></i>${CONFIGURED ? "Connected" : "Setup required"}</span><button class="icon-button" data-action="notifications" aria-label="Notifications">${icon("bell")}</button></div>
    </header><div class="content">${content}</div></main>${navMarkup("bottom-nav")}</div>`;
}
function balanceFor(currency) {
  const wallet = wallets.find((item) => item.currency === currency);
  return wallet ? formatMoney(wallet.available_balance, currency) : "—";
}
function transactionMarkup() {
  if (!transactions.length) return `<div class="empty-state"><div><div class="empty-symbol">${icon("receipt")}</div><div class="empty-title">${CONFIGURED ? "Your activity starts here" : "Your money, without the noise"}</div><p class="empty-copy">${CONFIGURED ? "Completed and pending account activity will appear here." : "Connect your secure account to see wallet activity. No sample transactions are shown."}</p></div></div>`;
  return `<div class="currency-list">${transactions.slice(0, 5).map((tx) => `<div class="currency-row"><div class="currency-info"><div class="currency-flag">${icon("receipt")}</div><div><div class="currency-name">${escapeHtml(tx.description || "Wallet transfer")}</div><div class="currency-caption">${new Date(tx.created_at).toLocaleString()} · ${escapeHtml(tx.status)}</div></div></div><div class="currency-amount">${escapeHtml(formatMoney(tx.amount, tx.currency))}</div></div>`).join("")}</div>`;
}
function homePage() {
  const greeting = profile?.display_name?.split(" ")[0] || "there";
  return `<div class="welcome-row"><div><div class="eyebrow">Your financial space</div><h1>Good day, ${escapeHtml(greeting)}.</h1><p class="subheading">Clarity for every move you make.</p></div><div class="date-pill">${new Intl.DateTimeFormat(undefined, { weekday: "short", month: "short", day: "numeric" }).format(new Date())}</div></div>
    <div class="grid hero-grid">
      <section class="card balance-card"><div class="card-topline"><span class="label">Available balance · MZN</span><span class="account-badge"><i class="status-dot"></i>${profile?.account_type === "business" ? "Business" : "Personal"}</span></div>
        <div class="balance-value">${balanceFor("MZN")} <small>MZN</small></div><div class="balance-foot">${wallets.length ? "Ledger balance · live from your account" : CONFIGURED ? "No wallet balance available yet" : "Connect an account to view your balance"}</div>
        <div class="balance-actions">${button(`${icon("send")} Send`, "send", "button-primary")}${button(`${icon("deposit")} Add money`, "deposit")}</div>
      </section>
      <section class="card activity-card"><div class="activity-header"><div><div class="label">Account activity</div><div class="activity-amount">${transactions.length || "—"}</div><div class="activity-caption">Recorded transactions</div></div><div class="empty-symbol">${icon("sparkle")}</div></div>
        <div class="chart" aria-label="No activity chart until transactions are recorded"><svg viewBox="0 0 360 96" preserveAspectRatio="none" role="img"><path class="chart-grid" d="M0 20H360M0 48H360M0 76H360"/></svg></div><div class="chart-labels"><span>Recorded activity</span><span>${transactions.length ? "Recent activity" : "No activity data"}</span></div>
      </section>
    </div>
    <section class="section"><div class="section-header"><div><div class="eyebrow">At your fingertips</div><h2 style="margin-top:7px">Quick actions</h2></div></div>
      <div class="grid quick-grid">${[["Send","send"],["Receive","receive"],["Deposit","deposit"],["Withdraw","withdraw"],["Pay","payments"],["Exchange","exchange"],["Shop","shop"],["Activity","transactions"]].map(([title,key]) => `<button class="quick-action" data-action="${title.toLowerCase()}"><span class="quick-icon">${icon(key)}</span><span>${title}</span></button>`).join("")}</div>
    </section>
    <div class="grid lower-grid">
      <section class="card panel"><div class="section-header"><h2>Recent activity</h2><button class="text-link" data-page="Wallet">View wallet</button></div>${transactionMarkup()}</section>
      <section class="card panel"><div class="section-header"><h2>Your currencies</h2><button class="text-link" data-page="Wallet">Manage</button></div>
        <div class="currency-list">${["MZN","USD","EUR","GBP","ZAR","CNY"].map((currency) => `<div class="currency-row"><div class="currency-info"><div class="currency-flag">${currency.slice(0,2)}</div><div><div class="currency-name">${currency}</div><div class="currency-caption">${currency === "MZN" ? "Mozambican Metical" : "Wallet not opened"}</div></div></div><div class="currency-amount">${escapeHtml(balanceFor(currency))}</div></div>`).join("")}</div>
        <div class="notice">${icon("lock")} Rates and additional currency wallets appear only when supported data and services are connected.</div>
      </section>
    </div>`;
}
function walletPage() {
  return `<div class="page-header"><div class="eyebrow">Your money, in one place</div><h1>Wallet</h1><p class="subheading">Balances are calculated from posted ledger entries.</p></div><section class="card page-card">
    <div class="section-header"><h2>Currency accounts</h2>${button(`${icon("exchange")} Exchange`, "exchange")}</div>
    <div class="currency-list">${(wallets.length ? wallets : ["MZN","USD","EUR","GBP","ZAR","CNY"].map((currency) => ({currency}))).map((wallet) => `<div class="currency-row"><div class="currency-info"><div class="currency-flag">${escapeHtml(wallet.currency.slice(0,2))}</div><div><div class="currency-name">${escapeHtml(wallet.currency)}</div><div class="currency-caption">${wallet.available_balance !== undefined ? "Available ledger balance" : "Not activated"}</div></div></div><div class="currency-amount">${escapeHtml(wallet.available_balance !== undefined ? formatMoney(wallet.available_balance,wallet.currency) : "—")}</div></div>`).join("")}</div>
    ${!wallets.length ? `<div class="notice">${icon("lock")} ${CONFIGURED ? "No wallet accounts are available. An account must be provisioned before you can hold funds." : "Set your Supabase URL and publishable key to connect wallet data."}</div>` : ""}
    </section><section class="card page-card section"><div class="section-header"><h2>Activity</h2><span class="label">${transactions.length} records</span></div>${transactionMarkup()}</section>`;
}
const pendingFeatures = {
  Payments: ["Payments", "Send and receive with confidence", "Internal wallet transfers are available only after your Supabase backend is configured. Mobile money, bank, QR, card, and international payment services require authorized partners."],
  Shopping: ["Shopping", "A considered way to shop", "Merchant discovery, checkout, order tracking, and refunds are pending partner integrations. No products or checkout are simulated."],
};
function infoPage(title, subtitle, description, controls = "") {
  return `<div class="page-header"><div class="eyebrow">JFA WALLET</div><h1>${escapeHtml(title)}</h1><p class="subheading">${escapeHtml(subtitle)}</p></div><section class="card page-card page-empty"><div class="empty-state"><div><div class="empty-symbol">${icon("lock")}</div><div class="empty-title">${escapeHtml(description)}</div><p class="empty-copy">${CONFIGURED ? "This service is not activated for this account." : "Connect a Supabase project to activate account-linked functionality."}</p>${controls ? `<div style="margin-top:15px">${controls}</div>` : ""}</div></div></section>`;
}
function profilePage() {
  const identity = session?.user?.email || session?.user?.phone || "Verified account";
  return `<div class="page-header"><div class="eyebrow">Your account</div><h1>Profile & security</h1><p class="subheading">Manage your account and security preferences.</p></div>
    <section class="card page-card"><div class="section-header"><h2>Personal details</h2><span class="label">User-specific</span></div><div class="currency-list">
      <div class="currency-row"><div class="currency-info"><div class="avatar">${escapeHtml(initials(profile?.display_name || identity))}</div><div><div class="currency-name">${escapeHtml(profile?.display_name || "Name not provided")}</div><div class="currency-caption">Display name</div></div></div></div>
      <div class="currency-row"><div><div class="currency-name">${escapeHtml(identity)}</div><div class="currency-caption">${session?.user?.email ? "Email sign-in" : "Phone sign-in"}</div></div></div>
      <div class="currency-row"><div><div class="currency-name">${escapeHtml(profile?.account_type || "Personal")}</div><div class="currency-caption">Account type</div></div></div>
    </div><div class="notice">${icon("lock")} KYC, two-factor authentication, and biometric login are not activated. Configure and verify them with approved providers before production use.</div>
    <div style="margin-top:18px">${button("Sign out", "logout")}</div></section>
    <section class="card page-card section"><div class="section-header"><h2>Security & services</h2></div>${infoRows([["Identity verification","Pending activation"],["Two-factor authentication","Pending activation"],["Devices and sessions","Supabase session"],["Cards and banking","Partner authorization required"]])}
      <div class="service-links">${[["Transfers","Transfers"],["Cards","Cards"],["Banking","Banking"],["Exchange","Exchange"],["Business","Business"],["Transactions","Transactions"]].map(([title,page]) => `<button class="button button-secondary" data-page="${page}">${title} ${icon("arrow")}</button>`).join("")}</div>
    </section>`;
}
function infoRows(rows) {
  return `<div class="currency-list">${rows.map(([name, status]) => `<div class="currency-row"><div class="currency-info"><div class="empty-symbol" style="width:30px;height:30px;margin:0">${icon("lock")}</div><div><div class="currency-name">${escapeHtml(name)}</div><div class="currency-caption">${escapeHtml(status)}</div></div></div><span class="backend-state"><i class="status-dot"></i>Not active</span></div>`).join("")}</div>`;
}
function pageContent() {
  if (currentPage === "Home") return homePage();
  if (currentPage === "Wallet") return walletPage();
  if (currentPage === "Profile") return profilePage();
  if (currentPage === "Transfers") return transferPage();
  if (currentPage === "Transactions") return `<div class="page-header"><div class="eyebrow">Your account activity</div><h1>Transactions</h1><p class="subheading">An account-scoped view of ledger activity.</p></div><section class="card page-card">${transactionMarkup()}</section>`;
  if (currentPage in pendingFeatures) {
    const [title, subtitle, desc] = pendingFeatures[currentPage];
    return infoPage(title, subtitle, desc, button("View wallet", "wallet"));
  }
  if (currentPage === "Banking") return infoPage("International banking", "Banking details only when issued by an authorized partner", "Virtual accounts and IBANs are unavailable until a licensed banking partner issues real account details.");
  if (currentPage === "Cards") return infoPage("Cards", "Card controls from an authorized issuer", "Virtual and physical cards, card controls, and card activity require an authorized card provider.");
  if (currentPage === "Exchange") return infoPage("Exchange", "Transparent currency conversion", "Live exchange rates and conversions are unavailable until a verified rate source and authorized conversion service are connected.");
  if (currentPage === "Business") return infoPage("Business", "Built for growing businesses", "Merchant wallets, payment links, employee permissions, and settlement services are pending onboarding and partner activation.");
  return profilePage();
}
function transferPage() {
  const availableCurrencies = wallets.map(({ currency }) => currency);
  const attempt = readTransferAttempt();
  if (!CONFIGURED) return infoPage("Transfers", "Secure internal wallet transfers", "Add your Supabase project configuration before starting a transfer.");
  if (!availableCurrencies.length) return infoPage("Transfers", "Secure internal wallet transfers", "No funded wallet accounts are available. Deposits and provider payment methods are not activated.");
  return `<div class="page-header"><div class="eyebrow">Move money securely</div><h1>Transfers</h1><p class="subheading">Internal JFA WALLET transfers only. No external payment is initiated.</p></div>
    <section class="card page-card"><div class="section-header"><h2>Send to a JFA WALLET account</h2><span class="backend-state"><i class="status-dot"></i>Internal only</span></div>
      <p class="subheading" style="margin:12px 0 20px">Transfers require a confirmed recipient account and sufficient available funds. Check the recipient and amount before confirming.</p>
      <form class="form-grid" id="transfer-form">
        <div class="field"><label for="recipient">Recipient email or phone</label><input id="recipient" name="recipient" autocomplete="off" placeholder="Recipient contact" value="${escapeHtml(attempt?.recipient || "")}" required></div>
        <div class="field"><label for="amount">Amount</label><input id="amount" name="amount" type="number" min="0.01" step="0.01" inputmode="decimal" placeholder="0.00" value="${escapeHtml(attempt?.amount || "")}" required></div>
        <div class="field"><label for="currency">Currency</label><select id="currency" name="currency">${availableCurrencies.map((currency) => `<option value="${escapeHtml(currency)}" ${attempt?.currency === currency ? "selected" : ""}>${escapeHtml(currency)} · ${escapeHtml(balanceFor(currency))} available</option>`).join("")}</select></div>
        <button class="button button-primary" type="submit">${icon("send")} Review transfer</button>
      </form>
      <div class="notice">${icon("lock")} Double-entry posting happens server-side. Transfer fees are currently zero for internal transfers; provider rails and external payouts are not enabled.</div>
    </section>`;
}
function render() {
  if (authMode === "reset" || authMode === "verify" || authMode === "recovery") {
    if (!session?.access_token || authMode !== "reset") return authMarkup();
  }
  if (!session?.access_token) return authMarkup();
  app.innerHTML = navShell(pageContent());
}
async function loadAccount() {
  if (!CONFIGURED || !session?.user?.id) { render(); return; }
  render();
  try {
    const userId = encodeURIComponent(session.user.id);
    const [profiles, accounts, activity] = await Promise.all([
      getAuthed(`/rest/v1/profiles?select=user_id,display_name,account_type&user_id=eq.${userId}&limit=1`),
      getAuthed(`/rest/v1/wallet_balances?select=wallet_id,currency,available_balance,pending_balance&owner_user_id=eq.${userId}&order=currency`),
      getAuthed(`/rest/v1/wallet_transactions?select=id,description,amount,currency,status,created_at&order=created_at.desc&limit=10`),
    ]);
    profile = profiles?.[0] || null;
    wallets = (accounts || []).map((row) => ({ id: row.wallet_id, ...row, available_balance: Number(row.available_balance) }));
    transactions = activity || [];
  } catch (error) {
    toast(error.message, true);
  }
  render();
}
function setAlert(message, success = false) {
  const el = document.querySelector("#auth-alert");
  if (!el) return;
  el.textContent = message;
  el.classList.toggle("success", success);
  el.classList.add("show");
}
function setBusy(value) {
  working = value;
  document.querySelector("#auth-form")?.classList.toggle("loading", value);
}
function contactPayload(contact) {
  return authChannel === "email" ? { email: contact } : { phone: contact };
}
async function submitAuth(event) {
  event.preventDefault();
  if (working) return;
  const form = new FormData(event.target);
  const contact = String(form.get("contact") || "").trim();
  const password = String(form.get("password") || "");
  setBusy(true);
  try {
    if (authMode === "recovery") {
      await authRequest("recover", contactPayload(contact));
      setAlert("If that account exists, password reset instructions have been sent.", true);
    } else if (authMode === "signup") {
      const response = await authRequest("signup", { ...contactPayload(contact), password, data: { display_name: String(form.get("displayName") || "").trim() } });
      if (response?.access_token) {
        saveSession(response);
        await loadAccount();
      } else {
        authMode = "verify";
        render();
        setAlert("Enter the verification code sent to your contact method.", true);
      }
    } else if (authMode === "verify") {
      const verifyType = authChannel === "email" ? "signup" : "sms";
      const response = await authRequest("verify", { ...contactPayload(contact), token: String(form.get("otp") || "").trim(), type: verifyType });
      if (response?.access_token) { saveSession(response); await loadAccount(); }
      else setAlert("Verification was accepted, but no session was returned. Sign in to continue.", true);
    } else if (authMode === "recovery") {
      await authRequest("recover", contactPayload(contact));
      setAlert("If that account exists, password reset instructions have been sent.", true);
    } else if (authMode === "reset") {
      if (!session?.access_token) throw new Error("Open the password recovery link sent to your email before setting a new password.");
      await api("/auth/v1/user", { method: "PUT", body: { password: String(form.get("newPassword") || "") } });
      authMode = "login";
      saveSession(null);
      render();
      toast("Password updated. Sign in with your new password.");
    } else {
      const response = await authRequest("token?grant_type=password", { ...contactPayload(contact), password });
      saveSession(response);
      profile = null; wallets = []; transactions = [];
      await loadAccount();
    }
  } catch (error) {
    setAlert(error.message, false);
  } finally {
    setBusy(false);
  }
}
async function submitTransfer(event) {
  event.preventDefault();
  if (working) return;
  const form = event.target;
  const data = new FormData(form);
  const recipient = String(data.get("recipient") || "").trim();
  const amount = String(data.get("amount") || "");
  const currency = String(data.get("currency") || "");
  if (!recipient || !Number.isFinite(Number(amount)) || Number(amount) <= 0 || !currency) {
    toast("Enter a valid recipient, amount, and currency.", true);
    return;
  }
  const confirmText = `Send ${formatMoney(amount, currency)} to ${recipient}? This action cannot be cancelled after posting.`;
  if (!window.confirm(confirmText)) return;
  const fingerprint = JSON.stringify([recipient.toLowerCase(), amount, currency]);
  let attempt = readTransferAttempt();
  if (attempt && attempt.fingerprint !== fingerprint) {
    toast("A prior transfer response is unresolved. Retry those exact details before starting another transfer.", true);
    return;
  }
  if (!attempt) {
    attempt = { fingerprint, recipient, amount, currency, idempotencyKey: crypto.randomUUID() };
    sessionStorage.setItem(transferAttemptStorageKey(), JSON.stringify(attempt));
  }
  const submitButton = form.querySelector('button[type="submit"]');
  submitButton.disabled = true;
  form.classList.add("loading");
  try {
    const transactionId = await getAuthed("/rest/v1/rpc/transfer_wallet", {
      method: "POST",
      body: {
        p_recipient_contact: recipient,
        p_amount: amount,
        p_currency: currency,
        p_idempotency_key: attempt.idempotencyKey,
      },
    });
    sessionStorage.removeItem(transferAttemptStorageKey());
    toast(`Transfer posted. Transaction ID: ${String(transactionId).replace(/^"|"$/g, "")}`);
    await loadAccount();
    currentPage = "Transactions";
    render();
  } catch (error) {
    if (error.status >= 400 && error.status < 500) sessionStorage.removeItem(transferAttemptStorageKey());
    toast(error.message, true);
  } finally {
    submitButton.disabled = false;
    form.classList.remove("loading");
  }
}
async function onClick(event) {
  const authModeButton = event.target.closest("[data-auth-mode]");
  const channelButton = event.target.closest("[data-channel]");
  const pageButton = event.target.closest("[data-page]");
  const actionButton = event.target.closest("[data-action]");
  if (authModeButton) {
    authMode = authModeButton.dataset.authMode;
    render();
    return;
  }
  if (channelButton) {
    authChannel = channelButton.dataset.channel;
    render();
    return;
  }
  if (pageButton) {
    currentPage = pageButton.dataset.page;
    render();
    return;
  }
  if (!actionButton) return;
  const action = actionButton.dataset.action;
  if (action === "logout") {
    try { if (CONFIGURED && session?.access_token) await api("/auth/v1/logout", { method: "POST" }); }
    catch (error) { toast(`Signed out locally. Remote session cleanup failed: ${error.message}`, true); }
    saveSession(null); profile = null; wallets = []; transactions = []; authMode = "login"; render();
  } else if (action === "wallet") {
    currentPage = "Wallet"; render();
  } else if (action === "send") {
    currentPage = "Transfers"; render();
  } else if (action === "notifications") {
    toast("No account notifications are available.");
  } else if (action === "transactions") {
    currentPage = "Transactions"; render();
  } else if (action === "shop") {
    currentPage = "Shopping"; render();
  } else if (action === "pay") {
    currentPage = "Payments"; render();
  } else {
    const pageMap = { receive: "Payments", deposit: "Payments", withdraw: "Payments", exchange: "Exchange", activity: "Transactions" };
    currentPage = pageMap[action] || "Payments";
    render();
    if (["deposit", "withdraw"].includes(action)) toast("Payment-provider integration is pending activation.");
  }
}
async function handleAuthCallback() {
  const url = new URL(window.location.href);
  const queryType = url.searchParams.get("type");
  const tokenHash = url.searchParams.get("token_hash");
  if (tokenHash && queryType) {
    try {
      const response = await authRequest("verify", { token_hash: tokenHash, type: queryType });
      if (response?.access_token) saveSession(response);
      history.replaceState({}, "", url.pathname);
    } catch (error) {
      history.replaceState({}, "", url.pathname);
      toast(`Verification could not be completed: ${error.message}`, true);
    }
  }
  const hash = new URLSearchParams(window.location.hash.slice(1));
  const accessToken = hash.get("access_token");
  if (accessToken && hash.get("type") === "recovery") {
    saveSession({ access_token: accessToken, refresh_token: hash.get("refresh_token"), user: null });
    authMode = "reset";
    history.replaceState({}, "", window.location.pathname);
  }
}
document.addEventListener("click", (event) => { void onClick(event); });
document.addEventListener("submit", (event) => {
  if (event.target.matches("#auth-form")) void submitAuth(event);
  if (event.target.matches("#transfer-form")) void submitTransfer(event);
});
if ("serviceWorker" in navigator) {
  navigator.serviceWorker.register("/service-worker.js").catch((error) => {
    console.error("JFA WALLET offline shell registration failed.", error);
  });
}
async function start() {
  await handleAuthCallback();
  if (session?.access_token && session.expires_at && session.expires_at * 1000 < Date.now() + 30000) await refreshSession();
  if (session?.access_token && CONFIGURED) await loadAccount();
  else render();
}
void start();
