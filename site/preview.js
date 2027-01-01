const $ = (selector) => document.querySelector(selector);
const choices = [...document.querySelectorAll('[data-view]')];
function changeDigit(correct) {
  $('#digit').textContent = correct ? '7' : '1';
  $('#digit').setAttribute('aria-label', correct ? 'Reset the fourth character to 1' : 'Change the fourth character from 1 to 7');
  $('#hint').textContent = correct ? 'Corrected to MAB7234' : 'Try changing 1 to 7';
  $('#fix').textContent = correct ? 'Try again' : 'Use 7 instead';
}
for (const button of choices) {
  button.addEventListener('click', () => {
    for (const choice of choices) choice.setAttribute('aria-pressed', String(choice === button));
    const correcting = button.dataset.view === 'fix';
    $('#fix-view').hidden = !correcting;
    $('#log-view').hidden = correcting;
    changeDigit(false);
  });
}
for (const target of [$('#digit'), $('#fix')]) {
  target.addEventListener('click', () => changeDigit($('#digit').textContent === '1'));
}
function showChecksums() {
  if (location.hash === '#verify') $('#verify').open = true;
  if (location.hash === '#packages') $('#packages').open = true;
}
$('.package-link').addEventListener('click', () => { $('#packages').open = true; });
$('.verify-link').addEventListener('click', () => { $('#verify').open = true; });
window.addEventListener('hashchange', showChecksums);
showChecksums();

// Select only a verified link generated at build time. Processor information
// stays in this browser. Missing or ambiguous hints keep the universal APK.
async function chooseAndroidPackage() {
  const device = navigator.userAgentData;
  if (device?.platform !== 'Android' || !device.getHighEntropyValues) return;
  const {architecture, bitness} = await device.getHighEntropyValues(['architecture', 'bitness']);
  const abi = new Map([
    ['arm-64', 'arm64-v8a'], ['arm-32', 'armeabi-v7a'], ['x86-64', 'x86_64']
  ]).get(architecture + '-' + bitness);
  if (!abi) return;
  const option = document.querySelector('[data-abi="' + abi + '"]');
  if (!option) return;
  $('.get.primary').href = $('#install-link').href = option.href;
  $('.get.primary small').textContent = 'APK · ' + option.dataset.size;
  $('#install-link span').textContent = 'Download APK · ' + option.dataset.size;
}
chooseAndroidPackage().catch(() => {});
