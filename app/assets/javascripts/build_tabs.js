// The tabs of the build forms (events_build, gatherings and organisations' build): moving to another tab first checks
// the fields so far, showing the first one that's invalid, and the new tab opens at the top. Configured by the page's
// #build-tabs-config: nav, the selector of the tabs' nav; and next, the text of a Next button to add at the foot of
// every tab but the last (left out where the page has none, or its own)

$(function () {
  const el = document.getElementById('build-tabs-config')
  if (!el) return
  const config = JSON.parse(el.textContent || '{}')
  const $nav = $(config.nav)
  const $tabs = $nav.find('a[data-bs-toggle="tab"]')
  const form = $nav.closest('form')[0]

  $tabs.on('show.bs.tab', function (e) {
    if (form.reportValidity()) return
    e.preventDefault()
    const $invalid = $(form).find(':invalid').first()
    $(window).scrollTop($invalid.offset().top - fixedHeaderHeight() - 36)
    $invalid.focus()
  })

  $tabs.on('shown.bs.tab', function () {
    window.scrollTo(0, 0)
  })

  if (config.next) {
    const $panes = $(form).find('.tab-pane')
    $panes.not(':last').each(function () {
      const nextTab = $(this).next().attr('id')
      $('<a href="javascript:;" class="next btn btn-primary"></a>').text(config.next).appendTo(this).on('click', function () {
        $tabs.filter('[href="#' + nextTab + '"]').tab('show')
      })
    })
  }
})
