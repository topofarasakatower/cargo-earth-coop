// Run checkPhoneProgress() in the local phone preview with the game's Angular runtime.
window.checkPhoneProgress = function () {
  const s = angular.element(document.querySelector('.cep')).scope().$parent
  const engineLua = window.bngApi.engineLua
  const sample = JSON.parse(JSON.stringify(career))
  const checked = []
  function check(condition, name) {
    if (!condition) throw new Error(name)
    checked.push(name)
  }
  function update(fn) { s.$apply(fn) }
  function body() { return document.querySelector('.cep-progress') }
  function text() { return body().innerText }
  function section(label) { return body().querySelector('section[aria-label="' + label + '"]') }
  window.bngApi.engineLua = function () {}
  try {
    update(function () {
      s.ready = true; s.min = false; s.s = phone(); s.s.screen = 'offline'
      s.openApp('progress'); s.career = JSON.parse(JSON.stringify(sample)); s.pageErrors = {}
    })
    check(text().includes('28 jobs to Veteran'), 'remaining rank jobs')
    check(section('Career rank').querySelector('progress').value === 32, 'native rank meter')
    check(section('Your firm').innerText.includes('Needed'), 'unmet firm requirements')
    check(section('Work experience').innerText.includes('68 jobs to maximum bonus'), 'experience remaining')
    check(section('Work experience').innerText.includes('Complete 5 box truck hauls'), 'locked work reason')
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
        const end = section('Speed cameras').getBoundingClientRect()
        const view = scroll.getBoundingClientRect()
        check(end.bottom <= view.bottom + 1, 'last section reachable: ' + dark + '/' + size)
        scroll.scrollTop = 0
      }
    }
    update(function () {
      s.career.completed = 80
      s.career.work[0].exp.jobs = 120
    })
    check(text().includes('0 jobs to Veteran') && !text().includes('-20 jobs'), 'over-goal rank clamped')
    check(section('Career rank').querySelector('progress').value === 60, 'over-goal native meter clamped')
    check(section('Work experience').innerText.includes('Maximum experience bonus reached'), 'maximum work bonus')
    update(function () { s.career.rank = 'Veteran'; delete s.career.nextRank; delete s.career.nextAt })
    check(text().includes('Highest rank reached') && !section('Career rank').querySelector('progress'), 'highest rank')
    update(function () {
      s.career.trucking = {free: true, van: 0, rigid: 0, semi: 0, vanGoal: 3, rigidGoal: 5, unlocked: 'semi'}
      s.career.firm = {founded: true, name: 'Local Logistics'}
    })
    check(section('Freight unlocks').innerText.includes('All freight tiers unlocked') &&
      !section('Freight unlocks').innerText.includes('Locked'), 'free-play freight')
    check(section('Your firm').innerText.includes('Local Logistics') &&
      !section('Your firm').querySelector('.cep-progress-check'), 'founded firm')
    update(function () { s.career = null })
    check(text().includes('Loading'), 'loading state')
    update(function () { s.pageErrors.career = 'Career request failed' })
    check(text().includes('Career request failed') && text().includes('Retry Progress') &&
      !text().includes('Loading'), 'error and retry state')
    update(function () { s.pageErrors = {}; s.career = {} })
    check(text().includes('not available yet') && !body().querySelector('progress'), 'unavailable state')
    update(function () { s.career = sample; s.menuOnly = true })
    check(!s.phonePanel() && text().includes('28 jobs to Veteran'), 'standalone progress retained')
    update(function () { s.menuOnly = false; s.dark = true; s.textSize = 'normal'; s.showApps() })
    check(document.querySelectorAll('.cep-app-grid button').length === 14, 'fourteen launcher apps')
    check(document.querySelector('.cep-app-home').scrollWidth <= document.querySelector('.cep-app-home').clientWidth,
      'launcher has no horizontal overflow')
    for (const dark of [false, true]) {
      for (const size of ['small', 'normal', 'large']) {
        update(function () { s.showApps(); s.dark = dark; s.textSize = size })
        const home = document.querySelector('.cep-app-home')
        const buttons = home.querySelectorAll('.cep-app-grid button')
        const last = buttons[buttons.length - 1]
        last.scrollIntoView({block: 'nearest'})
        const item = last.getBoundingClientRect()
        const view = home.getBoundingClientRect()
        check(home.scrollWidth <= home.clientWidth && item.top >= view.top && item.bottom <= view.bottom,
          'last launcher app reachable: ' + dark + '/' + size)
        last.click()
        check(s.currentApp.id === 'settings', 'last launcher app click: ' + dark + '/' + size)
      }
    }
    update(function () { s.textSize = 'normal'; s.dark = true })
    for (let i = 0; i < s.phoneApps.length; i++) {
      update(function () { s.showApps() })
      const button = document.querySelectorAll('.cep-app-grid button')[i]
      button.scrollIntoView({block: 'nearest'})
      button.click()
      check(s.currentApp.id === s.phoneApps[i].id && !s.launcher, 'launcher click route: ' + s.phoneApps[i].id)
    }
    update(function () { s.openApp('progress'); s.career = sample })
    body().querySelector('.cep-scroll').scrollTop = 0
    return {passed: checked.length, checked}
  } finally {
    window.bngApi.engineLua = engineLua
  }
}
