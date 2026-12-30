// Run checkPhoneEnvironment() in the local preview; fixtures never call the game.
window.checkPhoneEnvironment = function () {
  const s = angular.element(document.querySelector('.cep')).scope().$parent
  const bridge = window.bngApi.engineLua
  const checked = [], callbacks = [], commands = []
  const sample = {snow: 'off', traffic: false, ghosts: 0, radius: 900, limit: 150,
    snowAvailable: true, trafficAvailable: true}
  function check(ok, name) {
    if (!ok) throw new Error(name)
    checked.push(name)
  }
  function update(fn) { s.$apply(fn) }
  function body() { return document.querySelector('.cep-body[ng-if*="environment"]') }
  function section(label) { return body().querySelector('section[aria-label="' + label + '"]') }
  function click(button) { button.click() }
  window.bngApi.engineLua = function (command, callback) {
    commands.push(command); callbacks.push(callback)
  }
  try {
    update(function () {
      s.ready = true; s.min = false; s.s = phone(); s.st = settings
      s.env = null; s.pageErrors.env = null
      s.openApp('settings')
    })
    const entry = [...document.querySelectorAll('.cem button')].find(b => b.innerText === 'Environment')
    check(!!entry, 'Settings contains Environment')
    click(entry)
    check(s.panel === 'environment' && s.phonePanel(), 'local phone navigation')
    check(body().innerText.includes('Loading environment'), 'loading notice')
    update(function () { s.env = {...sample, snowAvailable: false, trafficAvailable: false} })
    check([...section('Snow precipitation').querySelectorAll('button')].filter(b => b.disabled).length === 2,
      'missing snow disables light and heavy')
    check(section('Local ghost traffic').querySelectorAll('button')[1].disabled, 'missing traffic disables On')
    update(function () { s.env = {...sample} })
    click(section('Snow precipitation').querySelectorAll('button')[1])
    check(commands.at(-1).includes('environmentDo, "snow", "light"'), 'Light click guarded bridge')
    update(function () { callbacks.pop()({...sample, snow: 'light'}) })
    check(section('Snow precipitation').querySelectorAll('button')[1].getAttribute('aria-pressed') === 'true',
      'selected snow state')
    click(section('Local ghost traffic').querySelectorAll('button')[1])
    check(commands.at(-1).includes('environmentDo, "traffic", true'), 'On click guarded bridge')
    update(function () { callbacks.pop()({...sample, snow: 'light', traffic: true, ghosts: 42}) })
    check(body().innerText.includes('42') && body().innerText.includes('900'), 'counts and loaded-area radius')
    for (const [mode, label] of [['waiting', 'Waiting for traffic server'], ['source', 'Shared source'],
      ['follower', 'Shared follower'], ['solo', 'Solo']]) {
      update(function () { s.env = {...sample, traffic: true, trafficSync: mode} })
      check(body().innerText.includes(label), 'traffic role: ' + mode)
    }
    check(body().innerText.includes('One shared zone around the source player'), 'shared zone limit is visible')
    update(function () {
      s.env = {...sample, trafficError: 'No cached shapes. Prepare Ghost Traffic in solo.'}
    })
    check(body().innerText.includes('Prepare Ghost Traffic in solo'), 'cache error visible')
    update(function () { s.pageErrors.env = 'Bridge unavailable' })
    check(!!body().querySelector('[role="alert"]') && body().innerText.includes('Bridge unavailable'),
      'page error visible')
    for (const dark of [false, true]) {
      for (const size of ['small', 'normal', 'large']) {
        update(function () { s.dark = dark; s.textSize = size })
        const scroll = body().querySelector('.cep-scroll')
        check(scroll.scrollWidth <= scroll.clientWidth, 'no horizontal overflow: ' + dark + '/' + size)
        const panel = document.querySelector('.cem-panel').getBoundingClientRect()
        const device = document.querySelector('.device').getBoundingClientRect()
        check(panel.left >= device.left && panel.right <= device.right &&
          panel.top >= device.top && panel.bottom <= device.bottom, 'phone containment: ' + dark + '/' + size)
        scroll.scrollTop = scroll.scrollHeight
        check(section('Local ghost traffic').getBoundingClientRect().bottom <= scroll.getBoundingClientRect().bottom + 1,
          'last control reachable: ' + dark + '/' + size)
        scroll.scrollTop = 0
      }
    }
    update(function () { s.dark = true; s.textSize = 'normal'; s.pageErrors.env = null; s.env = {...sample} })
    const back = [...body().querySelectorAll('button')].find(b => b.innerText === 'Back to Settings')
    click(back)
    check(s.panel === 'settings' && s.phonePanel(), 'Back keeps Settings inside phone')
    update(function () { s.openPanel('environment', null, true); s.env = {...sample} })
    return {passed: checked.length, checked}
  } finally {
    window.bngApi.engineLua = bridge
  }
}
