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
}
$('.verify-link').addEventListener('click', () => { $('#verify').open = true; });
window.addEventListener('hashchange', showChecksums);
showChecksums();
