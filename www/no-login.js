// Is copy me login NAHI hai: jo page kholta hai wo Admin ki tarah kaam karta hai.
window.SARV_GATE = {
  token: 'open',
  boot: function () {
    return Promise.resolve({ id: '00000000-0000-0000-0000-000000000001', name: 'ADMIN', primary_role: 'ADMIN_PIN', roles: ['ADMIN_PIN'] });
  }
};
if (!window.APP_CONFIG || /YOUR-/.test(window.APP_CONFIG.url + window.APP_CONFIG.anonKey)) {
  window.addEventListener('DOMContentLoaded', function () {
    var d = document.createElement('div');
    d.textContent = 'Setup baaki hai: config.js me apne Supabase project ka URL aur anon key likhein.';
    d.style.cssText = 'position:fixed;left:0;right:0;top:0;z-index:2147483647;background:#b91c1c;color:#fff;padding:12px;text-align:center;font:600 14px sans-serif';
    document.body.appendChild(d);
  });
}
