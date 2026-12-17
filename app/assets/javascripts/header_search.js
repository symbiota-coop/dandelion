// Shared by the header search and the messages search
function renderSearchAutocompleteItem (ul, item) {
  const icon = $('<i aria-hidden="true">').addClass('bi').css('margin-right', '0.35em')
  if (typeof item.icon === 'string' && /^bi-[a-z0-9-]+$/.test(item.icon)) {
    icon.addClass(item.icon)
  }
  return $('<li>')
    .append($('<a>').attr('data-value', item.value).append(icon).append($('<span>').text(item.label || '')))
    .appendTo(ul)
}

// The search modal (layouts/application.erb): as you type, the words themselves, which search /search, then what
// /search's autocomplete finds, each linking to its own page. Up and down move through them, Enter opens one
$(function () {
  const $modal = $('#search-modal')
  const $input = $('#header-search')
  const $results = $('#search-modal-results')
  if (!$modal.length) return
  // Each type's heading, in the page's language (layouts/application.erb)
  const sections = $results.data('sections') || {}

  // /search answers only from 3 characters
  const MIN_LENGTH = 3
  const DELAY = 200
  let timer = null
  let request = null
  let shownFor = null

  // The text, with each of the words searched for marked wherever it starts a word
  function highlighted (text, q) {
    const $span = $('<span>')
    const words = q.trim().split(/\s+/).filter(Boolean).map(function (word) {
      return word.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
    })
    if (!words.length) return $span.text(text)
    const pattern = new RegExp('(^|[^\\p{L}\\p{N}])(' + words.join('|') + ')', 'giu')
    let last = 0
    let match
    while ((match = pattern.exec(text)) !== null) {
      const start = match.index + match[1].length
      $span.append(document.createTextNode(text.slice(last, start)))
      $span.append($('<mark>').text(match[2]))
      last = start + match[2].length
      if (match[0].length === 0) pattern.lastIndex++
    }
    $span.append(document.createTextNode(text.slice(last)))
    return $span
  }

  function row (href, $thumb, name, subtitle, q) {
    const $text = $('<span class="search-modal-text">').append($('<span class="search-modal-name">').append(highlighted(name, q)))
    if (subtitle) $text.append($('<span class="search-modal-subtitle">').append(highlighted(subtitle, q)))
    return $('<li role="presentation">').append(
      $('<a class="search-modal-result" role="option" aria-selected="false">').attr('href', href).append($thumb, $text)
    )
  }

  function iconThumb (icon) {
    const $i = $('<i class="bi" aria-hidden="true">')
    if (typeof icon === 'string' && /^bi-[a-z0-9-]+$/.test(icon)) $i.addClass(icon)
    return $('<span class="search-modal-thumb search-modal-icon">').append($i)
  }

  function render (q, items) {
    $results.empty()
    if (!q.trim()) {
      $results.prop('hidden', true)
      $input.attr('aria-expanded', 'false')
      return
    }
    $results.append(row('/search?' + $.param({ q: q }), iconThumb('bi-search'), t('header_search.all_results', { q: q }), null, ''))
    // The items come a type at a time, each type under its heading. Its type is the prefix of its value (event:"Name")
    let $section = null
    let sectionType = null
    items.forEach(function (item) {
      if (typeof item.url !== 'string' || item.url.charAt(0) !== '/' || item.url.charAt(1) === '/') return
      const type = typeof item.value === 'string' ? item.value.split(':')[0] : ''
      if (!$section || type !== sectionType) {
        sectionType = type
        const id = 'search-modal-section-' + $results.children().length
        const $heading = $('<div class="search-modal-heading" role="presentation">').attr('id', id).text(sections[type] || '')
        $section = $('<ul class="list-unstyled mb-0" role="presentation">')
        $results.append($('<li role="group">').attr('aria-labelledby', id).append($heading, $section))
      }
      const $thumb = item.image
        ? $('<span class="search-modal-thumb">').append($('<img alt="" loading="lazy">').attr('src', item.image))
        : iconThumb(item.icon)
      if (item.icon === 'bi-person-fill') $thumb.addClass('search-modal-avatar')
      $section.append(row(item.url, $thumb, item.name || item.label || '', item.subtitle, q))
    })
    $results.prop('hidden', false)
    $input.attr('aria-expanded', 'true')
    select($results.find('.search-modal-result').first())
  }

  function select ($result) {
    $results.find('.search-modal-result').removeClass('active').attr('aria-selected', 'false')
    if (!$result.length) return
    $result.addClass('active').attr('aria-selected', 'true')
    $result[0].scrollIntoView({ block: 'nearest' })
  }

  // While what the words find is on its way, the search icon turns into a spinner
  function searching (on) {
    $modal.find('.search-modal-form > .bi').toggleClass('bi-search', !on).toggleClass('bi-slash-lg bi-spin', on)
  }

  function search () {
    const q = $input.val()
    if (q === shownFor) return
    clearTimeout(timer)
    if (request) request.abort()
    // The words show at once; what they find follows
    render(q, [])
    shownFor = q
    if (q.trim().length < MIN_LENGTH) return
    timer = setTimeout(function () {
      searching(true)
      request = $.getJSON('/search', { term: q })
      request.done(function (items) {
        if ($input.val() === q) render(q, Array.isArray(items) ? items : [])
      }).always(function () {
        searching(false)
        request = null
      })
    }, DELAY)
  }

  $input.on('input', search)

  $input.on('keydown', function (e) {
    const $all = $results.find('.search-modal-result')
    const index = $all.index($all.filter('.active'))
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      if (!$all.length) return
      e.preventDefault()
      const next = e.key === 'ArrowDown' ? Math.min(index + 1, $all.length - 1) : Math.max(index - 1, 0)
      select($all.eq(next))
    } else if (e.key === 'Enter' && index > 0) {
      // The first row is the form's own submit, so Enter on it submits as usual
      e.preventDefault()
      window.location.href = $all.eq(index).attr('href')
    }
  })

  $results.on('mousemove', '.search-modal-result', function () {
    if (!$(this).hasClass('active')) select($(this))
  })

  // On mobile the Search link is in the sidebar's offcanvas: close it, so the modal opens over the page rather than the menu
  $modal.on('show.bs.modal', function () {
    const sidebar = bootstrap.Offcanvas.getInstance('#sidebar')
    if (sidebar && $('#sidebar').hasClass('show')) sidebar.hide()
  })

  $modal.on('shown.bs.modal', function () {
    $input.trigger('focus').trigger('select')
  })
})
