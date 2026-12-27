// Theme: system, light or dark, remembered on this device only.
const root = document.documentElement;
const toggle = document.getElementById('theme-toggle');
const themes = ['system', 'light', 'dark'];
const prefersLight = matchMedia('(prefers-color-scheme: light)');

function applyTheme(pref) {
  root.dataset.themePref = pref;
  root.dataset.theme = pref === 'system' ? (prefersLight.matches ? 'light' : 'dark') : pref;
  const next = themes[(themes.indexOf(pref) + 1) % themes.length];
  toggle.setAttribute('aria-label', `Theme: ${pref}. Switch to ${next}`);
  try { localStorage.setItem('tidybar-theme', pref); } catch {}
}

applyTheme(root.dataset.themePref || 'system');
toggle.addEventListener('click', () =>
  applyTheme(themes[(themes.indexOf(root.dataset.themePref) + 1) % themes.length]));
prefersLight.addEventListener('change', () => {
  if (root.dataset.themePref === 'system') applyTheme('system');
});

// Screenshots
const pills = document.querySelectorAll('[data-view]');
pills.forEach((pill) => pill.addEventListener('click', () => {
  pills.forEach((other) => {
    other.classList.toggle('is-active', other === pill);
    other.setAttribute('aria-pressed', String(other === pill));
  });
  document.querySelectorAll('[data-frame]').forEach((frame) => { frame.hidden = frame.dataset.frame !== pill.dataset.view; });
  document.getElementById('caption').textContent = pill.dataset.caption;
}));

// Commands
const command = document.getElementById('command');
const copy = document.getElementById('copy');
const tabs = document.querySelectorAll('[data-command]');
tabs.forEach((tab) => tab.addEventListener('click', () => {
  tabs.forEach((other) => other.classList.toggle('is-active', other === tab));
  command.textContent = tab.dataset.command;
}));
copy.addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText(command.textContent);
    copy.textContent = 'Copied';
    setTimeout(() => { copy.textContent = 'Copy'; }, 1600);
  } catch {}
});
