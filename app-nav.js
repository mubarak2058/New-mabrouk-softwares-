/* Shared MABROUK TRADER'S navigation.
   Adds consistent page navigation without touching business logic or stored data. */
(() => {
  // auth.js owns the authenticated navigation; do not create a competing drawer or menu button.
  if (document.getElementById('mtSideMenu') || document.getElementById('mtMenuToggle')) return;
  const path = (location.pathname.split('/').pop() || 'index.html').toLowerCase();
  if (document.querySelector('.sidebar')) return;
  const oldHomeNav = document.querySelector('.layout > aside');
  if (oldHomeNav) oldHomeNav.remove();

  const links = [
    ['index.html','⌂','Home'],
    ['pos.html','▣','POS'],
    ['inventory.html','▤','Inventory'],
    ['stock-adjustments.html','↕','Stock Adjustments'],
    ['purchases.html','🧾','Purchases'],
    ['customers.html','♧','Customers'],
    ['sales.html','▱','Sales'],
    ['transaction-verification.html','✓','Verify Payments'],
    ['debts.html','▧','Debts'],
    ['savings.html','◈','Savings'],
    ['dashboard.html','▥','Dashboard'],
    ['reports.html','▤','Reports'],
    ['users.html','♙','Users'],
    ['settings.html','⚙','Settings'],
    ['control-room.html','⌘','Master Control'],
    ['emergency-recovery.html','🛟','Emergency Recovery'],
    ['records-vault.html','🗄','10-Year Records Vault']
  ];

  const aside = document.createElement('aside');
  aside.className = 'sidebar mt-shared-sidebar';
  aside.setAttribute('aria-label','Main navigation');
  const nav = document.createElement('nav');
  nav.className = 'nav';
  links.forEach(([href,glyph,label]) => {
    const a = document.createElement('a');
    a.href = href;
    a.innerHTML = '<span class="nav-icon" aria-hidden="true"></span>';
    a.querySelector('.nav-icon').textContent = glyph;
    a.append(document.createTextNode(label));
    if (path === href) {
      a.classList.add('active');
      a.setAttribute('aria-current','page');
    }
    nav.append(a);
  });
  const logout = document.createElement('a');
  logout.href = 'login.html';
  logout.className = 'mt-shared-logout';
  logout.dataset.logout = '';
  logout.innerHTML = '<span class="nav-icon" aria-hidden="true">⇥</span>Logout';
  nav.append(logout);
  aside.append(nav);
  const toggle = document.createElement('button');
  toggle.type = 'button';
  toggle.className = 'mt-menu-toggle';
  toggle.setAttribute('aria-label','Open navigation menu');
  toggle.setAttribute('aria-expanded','false');
  toggle.innerHTML = '<span></span><span></span><span></span>';
  toggle.addEventListener('click', () => {
    const open = document.body.classList.toggle('mt-menu-open');
    toggle.setAttribute('aria-expanded', String(open));
    toggle.setAttribute('aria-label', open ? 'Close navigation menu' : 'Open navigation menu');
  });
  document.body.append(aside, toggle);
  nav.addEventListener('click', event => {
    if (event.target.closest('a')) {
      document.body.classList.remove('mt-menu-open');
      toggle.setAttribute('aria-expanded','false');
      toggle.setAttribute('aria-label','Open navigation menu');
    }
  });

  const style = document.createElement('style');
  style.textContent = `
    .layout{display:block!important}
    .layout>main{margin-left:225px!important;max-width:calc(100% - 225px)!important}
    .mt-shared-sidebar{position:fixed!important;left:0;top:68px;bottom:0;width:225px;padding:16px 10px;overflow-y:auto;z-index:18;background:#fff;border-right:1px solid #e6b8c0;box-shadow:5px 0 18px rgba(80,0,20,.05)}
    .mt-shared-sidebar .nav{display:flex;flex-direction:column;gap:3px}
    .mt-shared-sidebar .nav a{display:flex;align-items:center;gap:10px;padding:11px 12px;border-radius:9px;color:#171014;text-decoration:none;font-size:13px;font-weight:650;white-space:nowrap}
    .mt-shared-sidebar .nav a:hover,.mt-shared-sidebar .nav a.active{background:#c90024!important;color:#fff!important}
    .mt-shared-sidebar .nav-icon{width:20px;flex:0 0 20px;text-align:center;font-size:16px}
    .mt-shared-sidebar .mt-shared-logout{margin-top:12px;color:#c90024}
    body.mt-has-shared-nav .page,body.mt-has-shared-nav .wrap,body.mt-has-shared-nav>main{margin-left:225px!important;max-width:calc(100% - 225px)!important}
    body.mt-has-shared-nav main{max-width:calc(100% - 225px)}
    .mt-menu-toggle{display:none}
    @media(max-width:700px){
      .mt-menu-toggle{display:flex!important;position:fixed!important;top:8px!important;left:8px!important;right:auto!important;bottom:auto!important;width:50px!important;height:46px!important;padding:9px!important;z-index:2147483647!important;pointer-events:auto!important;flex-direction:column!important;justify-content:center!important;align-items:center!important;gap:5px!important;background:#c90024!important;border:2px solid #fff!important;border-radius:10px!important;box-shadow:0 3px 12px rgba(0,0,0,.3)!important;cursor:pointer!important;touch-action:manipulation!important;-webkit-tap-highlight-color:transparent!important}
      .mt-menu-toggle span{display:block!important;width:23px!important;height:3px!important;background:#fff!important;border-radius:3px!important;pointer-events:none}
      .mt-shared-sidebar{position:fixed!important;left:0!important;top:0!important;bottom:0!important;width:min(82vw,280px)!important;max-height:none!important;padding:64px 10px 16px!important;z-index:100000!important;overflow-y:auto!important;transform:translateX(-105%);transition:transform .2s ease!important;box-shadow:8px 0 28px rgba(0,0,0,.25)!important}
      body.mt-menu-open .mt-shared-sidebar{transform:translateX(0)!important}
      body.mt-menu-open:after{content:"";position:fixed;inset:0;background:rgba(0,0,0,.38);z-index:99998}
      .mt-shared-sidebar .nav{display:flex;flex-direction:column;gap:3px;overflow:visible}
      .mt-shared-sidebar .nav a{font-size:14px;padding:13px 12px;gap:10px}
      .layout>main{margin-left:0!important;max-width:100%!important}
    }
    @media(max-width:430px){
      .mt-shared-sidebar{position:fixed!important;top:0!important;bottom:0!important;width:min(82vw,280px)!important;max-height:none!important;border-right:1px solid #e6b8c0;border-bottom:0;padding:64px 10px 16px!important}
      .mt-shared-sidebar .nav{flex-direction:column;overflow:visible;white-space:normal}
      .mt-shared-sidebar .nav a{flex:0 0 auto}
      body.mt-has-shared-nav .page,body.mt-has-shared-nav .wrap,body.mt-has-shared-nav>main{margin-left:0!important;max-width:100%!important}
      body.mt-has-shared-nav main{max-width:100%}
    }`;
  document.head.append(style);
  document.body.classList.add('mt-has-shared-nav');
})();