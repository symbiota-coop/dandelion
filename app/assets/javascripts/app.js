// Leave column alignment to our templates (text-end), rather than DataTables right-aligning numbers and dates
if (window.DataTable) {
  ['num', 'num-fmt', 'html-num', 'html-num-fmt', 'date'].forEach(function (type) {
    DataTable.type(type, 'className', '')
  })
  // in the page's language (js.app.tables)
  $.extend(true, DataTable.defaults, {
    language: {
      aria: { orderable: t('app.tables.orderable'), orderableReverse: t('app.tables.orderable_reverse'), orderableRemove: t('app.tables.orderable_remove') },
      emptyTable: t('app.tables.empty_table'),
      zeroRecords: t('app.tables.zero_records'),
      search: t('app.tables.search'),
      info: t('app.tables.info'),
      infoEmpty: t('app.tables.info_empty'),
      infoFiltered: t('app.tables.info_filtered'),
      lengthMenu: t('app.tables.length_menu'),
      loadingRecords: t('app.tables.loading'),
      paginate: { first: t('app.tables.first'), last: t('app.tables.last'), next: t('app.tables.next'), previous: t('app.tables.previous') }
    }
  })
}

// Generated avatars (.avatar-initials, app.css) take the theme behind them once their stencil has loaded, so they start
// white rather than as a block of colour: those already loaded when this runs, and any that load later, including in
// content loaded later (load doesn't bubble, so this listens in the capture phase)
document.querySelectorAll('img.avatar-initials').forEach(function (img) {
  if (img.complete && img.naturalWidth) img.classList.add('avatar-loaded')
})
document.addEventListener('load', function (e) {
  if (e.target.matches && e.target.matches('img.avatar-initials')) e.target.classList.add('avatar-loaded')
}, true)

// Event times in cards that every viewer shares (local_time_tag, date_helpers.rb): the server writes them in the event's
// zone, and those meant for the viewer's zone (online events and those with no zone) carry their times, to be written
// here in the viewer's, as Ruby formats them (lib/patches/date_formats.rb): their account's (the time-zone meta tag,
// layouts/_head.erb), or failing that the browser's. Content loaded later is rewritten as it arrives
function localTimeFormat (options) {
  const timeZone = document.querySelector('meta[name="time-zone"]')?.content
  try {
    return new Intl.DateTimeFormat('en-US', { ...options, timeZone })
  } catch { // A zone the browser doesn't know
    return new Intl.DateTimeFormat('en-US', options)
  }
}
const localTimeParts = localTimeFormat({
  weekday: 'short', day: 'numeric', month: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit', hourCycle: 'h23', timeZoneName: 'longOffset'
})
const localTimeZoneName = localTimeFormat({ timeZoneName: 'short' })
const localWeekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']

// A date in one of the page's language's formats (dandelion_dates and date in its dates.yml), as LocaleDates.date does
function localDate (format, parts) {
  const names = window.translations.date
  const formats = window.translations.dandelion_dates
  const suffix = [11, 12, 13].includes(parts.day % 100) ? 'th' : ({ 1: 'st', 2: 'nd', 3: 'rd' }[parts.day % 10] || 'th')
  const pattern = format === 'month_year' ? names.formats.month_year : formats[format]
  return pattern.replace('%{day}', formats.ordinal_days ? parts.day + suffix : parts.day).replace(/%([abBY])/g, function (_, code) {
    return { a: names.abbr_day_names[parts.weekday], b: names.abbr_month_names[parts.month], B: names.month_names[parts.month], Y: parts.year }[code]
  })
}

// 2pm, 2:30pm, or 14 Uhr, 14:30, as LocaleDates.clock does without zero minutes
function localClock (parts) {
  const minutes = parts.minute === '00' ? '' : ':' + parts.minute
  if (window.translations.dandelion_dates.twelve_hour) return `${parts.hour % 12 || 12}${minutes}${parts.hour < 12 ? 'am' : 'pm'}`
  return minutes ? `${parts.hour}${minutes}` : window.translations.dandelion_dates.on_the_hour.replace('%{hour}', parts.hour)
}

function localTimeOf (iso) {
  const date = new Date(iso)
  const raw = Object.fromEntries(localTimeParts.formatToParts(date).map(part => [part.type, part.value]))
  const parts = { weekday: localWeekdays.indexOf(raw.weekday), day: Number(raw.day), month: Number(raw.month), year: raw.year, hour: Number(raw.hour), minute: raw.minute }
  const offset = raw.timeZoneName.replace('GMT', '') || '+00:00'
  const name = localTimeZoneName.formatToParts(date).find(part => part.type === 'timeZoneName').value
  return {
    date: localDate('default', parts),
    day: localDate('no_year', parts),
    month: localDate('month_year', parts),
    time: localClock(parts),
    // Ruby's %Z, where the browser has a name for the zone rather than an offset
    zone: `${/^[A-Z]+$/.test(name) ? name + ' ' : ''}(UTC ${offset})`
  }
}

function localTimeText (format, start, end) {
  const sameDay = start.date === end.date
  const when = sameDay ? `${start.date}, ${start.time} – ${end.time}` : `${start.date}, ${start.time} – ${end.date}, ${end.time}`
  switch (format) {
    case 'when': return when
    case 'when_zone': return `${when} ${start.zone}`
    case 'start_date': return `${sameDay ? start.day : t('app.starts', { day: start.day })}`
    case 'start_month': return start.month
  }
}

function localTimes (root) {
  const elements = root.matches('[data-local-time]') ? [root] : root.querySelectorAll('[data-local-time]')
  elements.forEach(function (el) {
    const text = localTimeText(el.dataset.localTime, localTimeOf(el.dataset.start), localTimeOf(el.dataset.end))
    if (text) el.textContent = text
    el.removeAttribute('data-local-time')
  })
}

$(function () {
  localTimes(document.body)
  new MutationObserver(function (mutations) {
    mutations.forEach(function (mutation) {
      mutation.addedNodes.forEach(function (node) { if (node.nodeType === Node.ELEMENT_NODE) localTimes(node) })
    })
  }).observe(document.body, { childList: true, subtree: true })
})

$(function () {
  // One tooltip handler for the whole page, so content loaded later needs no setup.
  // Sidebar links have their own, which only show when the sidebar is minified (see _nav.erb); the moon beside the
  // sidebar's logo (layouts/application.erb) always has one
  new bootstrap.Tooltip(document.body, {
    selector: '[data-bs-toggle="tooltip"]:not(#sidebar *), .sidebar-moon',
    html: true,
    // With no room above (a button near the top of the page, now there's no top bar), open below rather than to the
    // side, where it would cover the buttons beside it (_resourceship.erb's Following dropdown covered Showing on your profile)
    fallbackPlacements: ['top', 'bottom'],
    // The title, or failing that the span after the element. Bootstrap moves title to data-bs-original-title
    title: function (el) {
      return $(el).attr('data-bs-original-title') || $(el).attr('title') || $(el).next('span').html()
    }
  })

  // View as buttons show their labels from 992px, so only smaller screens need their tooltips (_view_as.erb)
  $(document).on('show.bs.tooltip', '.segmented [data-bs-toggle="tooltip"]', function (e) {
    if (window.matchMedia('(min-width: 992px)').matches) e.preventDefault()
  })

  // An account's email copies on click, its tooltip then saying so (accounts/_account.erb)
  $(document).on('click', '.account-email', function (e) {
    e.preventDefault()
    navigator.clipboard.writeText($(this).text().trim())
    const tooltip = bootstrap.Tooltip.getOrCreateInstance(this)
    tooltip.setContent({ '.tooltip-inner': t('app.copied') })
    tooltip.show()
  })
  $(document).on('hidden.bs.tooltip', '.account-email', function () {
    bootstrap.Tooltip.getInstance(this)?.setContent({ '.tooltip-inner': $(this).attr('data-bs-original-title') })
  })

  // A file's Copy URL link copies its URL, then says so for 2 seconds (pmails/_attachments.erb). Bound here, once a page,
  // as the files list is a pagelet: bound in it, each reload added another handler, so a click copied once for each
  $(document).on('click', '.copy-url-btn', function () {
    const $link = $(this)
    navigator.clipboard.writeText($link.data('url')).then(() => {
      const originalHtml = $link.html()
      $link.html('<i class="bi bi-clipboard-check"></i> ' + t('app.copied'))
      setTimeout(() => $link.html(originalHtml), 2000)
    })
  })

  // A tooltip on a dropdown (_organisationship.erb) hides when its menu opens, and stays hidden while it's open
  $(document).on('show.bs.dropdown', function (e) {
    const tooltipEl = $(e.target).closest('[data-bs-toggle="tooltip"]')[0]
    const tooltip = tooltipEl && bootstrap.Tooltip.getInstance(tooltipEl)
    if (tooltip) tooltip.hide()
  })
  $(document).on('show.bs.tooltip', '[data-bs-toggle="tooltip"]', function (e) {
    if ($(this).find('[data-bs-toggle="dropdown"].show').length) e.preventDefault()
  })

  // The fixed header's height and #content's padding as custom properties, for layouts that fill the rest of
  // the screen (messages.css), updated on resize
  function syncFixedHeaderHeight () {
    document.documentElement.style.setProperty('--fixed-header-height', fixedHeaderHeight() + 'px')

    const content = document.getElementById('content')
    if (content) {
      const contentStyle = getComputedStyle(content)
      document.documentElement.style.setProperty('--content-padding-top', contentStyle.paddingTop)
      document.documentElement.style.setProperty('--content-padding-bottom', contentStyle.paddingBottom)
    }
  }

  syncFixedHeaderHeight()
  $(window).on('resize', syncFixedHeaderHeight)

  // Send data-method="post" links (destroy links among them) as a POST, once confirm.js has confirmed them. Only those:
  // the sanitizer strips data-* attributes from user content, so a link there can't make the viewer POST.
  // This listens in the capture phase, so it runs before any other click handler
  document.addEventListener('click', function (e) {
    if (!e.target.closest) return
    const link = e.target.closest('a[data-method="post"]')
    if (!link) return
    // pagelets.js sends pagelet-trigger links inside a pagelet itself
    if (link.classList.contains('pagelet-trigger') && link.closest('[data-pagelet-url]')) return
    e.preventDefault()
    $('<form>', { method: 'post', action: link.href }).hide().appendTo(document.body)[0].submit()
  }, true)

  // While #modal shows something with a page of its own (a private session, a gathering application), the
  // address bar shows that page's URL, to copy or share: going back closes the modal, as closing it goes back to the
  // page's own address
  function pushModalUrl (url) {
    if (window.location.pathname === url) return
    history.pushState({ modalUrl: url }, '', url)
    $('#modal').one('hidden.bs.modal', function () {
      if (history.state && history.state.modalUrl === url) history.back()
    })
  }

  // Going back from a modal's address closes the modal
  window.addEventListener('popstate', function () {
    const $modal = $('#modal')
    if ($modal.hasClass('show') && !(history.state && history.state.modalUrl)) $modal.modal('hide')
  })

  // Open a person's profile in #modal, from an avatar or name with data-account-username. Not from inside the modal,
  // which would replace the profile being shown
  $(document).on('click', '[data-account-username]', function () {
    if ($(this).closest('#modal').length) return
    $('#modal .modal-content').load('/u/' + $(this).attr('data-account-username'), function () {
      $('#modal').modal('show')
      hideTooltips()
    })
  })

  // Opening a modal hides the page's scrollbar and pads the body to make up for it, in two steps: in between, the
  // content is briefly wider, its text reflows shorter, and the browser's scroll anchoring moves the page to keep
  // what's in view in place, which it then isn't (a profile scrolled down moved 26px). So no anchoring while a modal
  // opens or closes; afterwards it's back, for content that loads in above where someone is reading
  $(document).on('show.bs.modal hide.bs.modal', function () {
    document.documentElement.style.overflowAnchor = 'none'
  })
  $(document).on('shown.bs.modal hidden.bs.modal', function () {
    document.documentElement.style.overflowAnchor = ''
  })

  // A link with data-open-in-modal opens its page in #modal: the route answers the background request with just the
  // modal's contents (_modal_content.erb), and the link's href stays a page of its own to fall back on.
  // On a desktop its edit form starts at its first field. Not on a touch screen (pointer: coarse, as in confirm.js),
  // where a focused field brings up the keyboard over the form. Only these: other things #modal shows (an application,
  // a profile) may have a form further down, like a discussion's, which shouldn't take the focus,
  // and a form these show that isn't what the link is for says so with data-no-autofocus (a private session's Vouch),
  // as does a link whose page isn't a form to fill in (a gathering application, which has a discussion further down).
  // data-modal-size="lg" (or "xl") widens it until it closes, for content in two columns, like a private session.
  // data-modal-push-url: while it's open the address bar shows the page it opened (pushModalUrl)
  $(document).on('click', 'a[data-open-in-modal]', function (e) {
    e.preventDefault()
    const size = $(this).attr('data-modal-size')
    const autofocus = !$(this).is('[data-no-autofocus]') && !window.matchMedia('(pointer: coarse)').matches
    const pushUrl = $(this).is('[data-modal-push-url]') ? $(this).attr('href') : null
    $('#modal .modal-content').load($(this).attr('href'), function () {
      const $modal = $('#modal')
      if (size) {
        $modal.find('.modal-dialog').addClass('modal-' + size)
        $modal.one('hidden.bs.modal', function () { $modal.find('.modal-dialog').removeClass('modal-' + size) })
      }
      if (pushUrl && !$modal.hasClass('show')) pushModalUrl(pushUrl)
      const focusFirstField = function () {
        if (!autofocus) return
        $modal.find('form').not('[data-no-autofocus]').find('input:visible, textarea:visible, select:visible').not('[type=hidden]').first().trigger('focus')
      }
      // Already open (a link inside the modal), it won't fire shown.bs.modal again
      if ($modal.hasClass('show')) focusFirstField()
      else $modal.one('shown.bs.modal', focusFirstField).modal('show')
      hideTooltips()
    })
  })

  // A form with data-save-in-modal saves in #modal rather than leaving it: it posts in the background (an image too,
  // and CKEditor's text, which it otherwise writes back only as a page submits). With errors, the form comes back in
  // the modal; saved, the route's answer says where the record now is (data-saved-path), and that page opens, with
  // the route's flash saying it was saved
  $(document).on('submit', '#modal form[data-save-in-modal]', function (e) {
    e.preventDefault()
    const form = this
    $(form).find('textarea.wysiwyg').each(function () {
      if (this.ckeditorInstance) this.ckeditorInstance.updateSourceElement()
    })
    $.ajax({ url: form.action, method: 'POST', data: new FormData(form), processData: false, contentType: false }).done(function (html) {
      // Looked for in the answer unparsed into the page, where its scripts would run
      const savedPath = $('<div>').append($.parseHTML(html)).find('[data-saved-path]').attr('data-saved-path')
      if (savedPath) window.location.href = savedPath
      else $('#modal .modal-content').html(html)
    })
  })

  // Opening the notifications or messages dropdown (_nav.erb) marks them as checked: the unread dot (.with-label) goes,
  // from the mobile menu button too once neither is unread, and data-check-url records it
  $(document).on('click', '[data-check-url]', function () {
    $(this).removeClass('with-label')
    if (!$('[data-check-url].with-label').length) $('#header .navbar-toggler').removeClass('with-label')
    $.post($(this).attr('data-check-url'))
  })

  // Open the photo a /g/:slug#photo-:id link points to
  if (window.location.hash.startsWith('#photo-')) {
    $('[data-bs-target]').filter(function () { return $(this).attr('data-bs-target') === window.location.hash }).trigger('click')
  }
})
