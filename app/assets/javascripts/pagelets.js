$(function () {
  'use strict'

  const OPACITY_LOADING = '0.3'
  const OPACITY_LOADED = '1'

  // ─────────────────────────────────────────────────────────────
  // Page Visibility Tracking
  // ─────────────────────────────────────────────────────────────

  let pageIsVisible = !document.hidden

  document.addEventListener('visibilitychange', function () {
    pageIsVisible = !document.hidden

    // When page becomes visible again, immediately refresh all pagelets
    if (pageIsVisible) {
      $('[data-pagelet-refresh][data-pagelet-refresh-registered]').each(function () {
        const pagelet = $(this)
        if (!pagelet[0].hasAttribute('data-pagelet-refresh-paused') && $.contains(document, pagelet[0]) && pageletRefreshWanted(pagelet)) {
          reloadPagelet(pagelet, function (changed) {
            bindRefreshPauseForPagelet(pagelet)
            if (changed) refreshAlsoPagelet(pagelet)
          })
        }
      })
    }
  })

  // ─────────────────────────────────────────────────────────────
  // Helper Functions
  // ─────────────────────────────────────────────────────────────

  function setPageletLoading (pagelet) {
    if (!pagelet.is('[data-pagelet-no-opacity-change]')) {
      pagelet.css('opacity', OPACITY_LOADING)
    }
  }

  function setPageletLoaded (pagelet) {
    if (!pagelet.is('[data-pagelet-no-opacity-change]')) {
      pagelet.css('opacity', OPACITY_LOADED)
    }
  }

  function pageletPath (url) {
    if (!url) return ''
    try {
      return new URL(url, window.location.origin).pathname
    } catch {
      return String(url).split('?')[0]
    }
  }

  function findPageletsByUrl (url) {
    const exact = $('[data-pagelet-url="' + url + '"]')
    if (exact.length) return exact
    const path = pageletPath(url)
    return $('[data-pagelet-url]').filter(function () {
      return pageletPath($(this).attr('data-pagelet-url')) === path
    })
  }

  function refreshAlsoPagelet (pagelet) {
    const alsoUrl = pagelet.attr('data-pagelet-also')
    if (!alsoUrl) return
    alsoUrl.split(',').forEach(function (url) {
      url = url.trim()
      if (!url) return
      const alsoPagelet = findPageletsByUrl(url)
      if (alsoPagelet.length) reloadPagelet(alsoPagelet)
    })
  }

  // A pagelet with data-pagelet-refresh-while refreshes only while its content has an element matching that selector,
  // like a summary's "Generating…" line
  function pageletRefreshWanted (pagelet) {
    const selector = pagelet.attr('data-pagelet-refresh-while')
    return !selector || pagelet.find(selector).length > 0
  }

  function bindRefreshPauseForPagelet (pagelet) {
    pagelet.find("a[href='javascript:;']").on('click', function () {
      pagelet.attr('data-pagelet-refresh-paused', 'true')
    })
  }

  function pageletAttrRoot ($root, attr) {
    return $root.find('[' + attr + ']').addBack('[' + attr + ']')
  }

  function reloadPagelet (pagelet, callback) {
    const url = pagelet.attr('data-pagelet-url')
    const preserve = pageletAttrRoot(pagelet, 'data-pagelet-stamp').length ||
      pageletAttrRoot(pagelet, 'data-pagelet-pin-bottom').length

    if (!preserve) {
      pagelet.load(url, function () {
        if (callback) callback(true)
      })
      return
    }

    const currentStamp = pageletAttrRoot(pagelet, 'data-pagelet-stamp').attr('data-pagelet-stamp')

    // With a stamp, the server can reply 304 (empty body) when nothing has changed
    $.ajax({ url, headers: currentStamp ? { 'X-Pagelet-Stamp': currentStamp } : {} }).done(function (html, status, xhr) {
      if (xhr.status === 304) {
        if (callback) callback(false)
        return
      }

      const incoming = $('<div>').append($.parseHTML(html, document, false))
      const incomingStamp = pageletAttrRoot(incoming, 'data-pagelet-stamp').attr('data-pagelet-stamp')

      if (incomingStamp && incomingStamp === currentStamp) {
        if (callback) callback(false)
        return
      }

      const scroller = pageletAttrRoot(pagelet, 'data-pagelet-pin-bottom')[0]
      const nearBottom = !scroller || (scroller.scrollHeight - scroller.scrollTop - scroller.clientHeight) < 48
      const scrollTop = scroller ? scroller.scrollTop : 0

      pageletAttrRoot(incoming, 'data-pagelet-pin-bottom').removeClass('thread-scroll-prepin')
      pagelet.empty().append(incoming.contents())

      const next = pageletAttrRoot(pagelet, 'data-pagelet-pin-bottom')[0]
      if (next) next.scrollTop = nearBottom ? next.scrollHeight : scrollTop
      if (callback) callback(true)
    })
  }

  // A save the server refused (a 422, its body saying why) shows by the form's field, which stays open to correct
  function showFormError ($form, message) {
    $form.find('.pagelet-form-error').remove()
    const $field = $form.find('input:visible, select:visible, textarea:visible').last()
    $field.addClass('is-invalid')
    $('<div class="invalid-feedback pagelet-form-error"></div>').text(message).insertAfter($field)
  }

  function postLoad (pagelet) {
    setPageletLoaded(pagelet)
    hideTooltips()
    pagelet.removeAttr('data-pagelet-refresh-paused')
    refreshAlsoPagelet(pagelet)
  }

  // ─────────────────────────────────────────────────────────────
  // Form Submission Handler
  // ─────────────────────────────────────────────────────────────

  $(document).on('submit', '[data-pagelet-url] form:not(.no-trigger)', function () {
    const $form = $(this)
    const pagelet = $form.closest('[data-pagelet-url]')

    // A field that submits on change, beside its own submit button, submits twice when the button is clicked straight
    // after an edit (once on the blur, once on the click), so skip a submit while the form's last one is in flight
    if ($form.data('submitting')) return false

    setPageletLoading(pagelet)

    if ($form.hasClass('no-submit')) {
      reloadPagelet(pagelet, function () { postLoad(pagelet) })
      return false
    }

    $form.data('submitting', true)
    $.post($form.attr('action'), $form.serialize(), function () {
      reloadPagelet(pagelet, function () { postLoad(pagelet) })
    }).fail(function (xhr) {
      setPageletLoaded(pagelet)
      if (xhr.status === 422 && xhr.responseText) showFormError($form, xhr.responseText)
    }).always(function () {
      $form.removeData('submitting')
    })

    return false
  })

  // ─────────────────────────────────────────────────────────────
  // Click Handlers
  // ─────────────────────────────────────────────────────────────

  $(document).on('click', '[data-pagelet-url] a.pagelet-trigger', function () {
    const $link = $(this)
    const pagelet = $link.closest('[data-pagelet-url]')
    setPageletLoading(pagelet)

    const href = $link.attr('href')
    // Only links our templates mark data-method="post" (destroy links among them), which user content can't carry
    const request = $link.attr('data-method') === 'post' ? $.post : $.get
    request(href, function () {
      reloadPagelet(pagelet, function () { postLoad(pagelet) })
    }).fail(function () {
      setPageletLoaded(pagelet)
    })

    return false
  })

  $(document).on('click', '[data-pagelet-url] .pagination a', function () {
    // Allow normal navigation in minimal mode
    if (window.location.search.includes('minimal=')) {
      return true
    }

    const $link = $(this)
    const pagelet = $link.closest('[data-pagelet-url]')
    const href = $link.attr('href')

    pagelet.attr('data-pagelet-url', href)
    setPageletLoading(pagelet)

    pagelet.load(href, function () {
      setPageletLoaded(pagelet)
      hideTooltips()

      if (pagelet.attr('data-pagelet-scroll') !== 'false') {
        const headerHeight = $('#header').length ? $('#header').height() : 0
        const scrollTarget = pagelet.offset().top - headerHeight - 20
        window.scrollTo(0, scrollTarget)
      }
    })

    return false
  })

  // ─────────────────────────────────────────────────────────────
  // Auto-refresh Pagelets
  // ─────────────────────────────────────────────────────────────

  function initPageletRefresh () {
    $('[data-pagelet-refresh]:not([data-pagelet-refresh-registered])').each(function () {
      const pagelet = $(this)
      pagelet.attr('data-pagelet-refresh-registered', 'true')

      function performRefresh () {
        // Stop refreshing if pagelet was removed from DOM (prevents memory leak)
        if (!$.contains(document, pagelet[0])) {
          clearInterval(intervalId)
          return
        }

        // Skip refresh if page is not visible (tab in background)
        if (!pageIsVisible) {
          return
        }

        if (!pagelet[0].hasAttribute('data-pagelet-refresh-paused') && pageletRefreshWanted(pagelet)) {
          reloadPagelet(pagelet, function (changed) {
            bindRefreshPauseForPagelet(pagelet)
            if (changed) refreshAlsoPagelet(pagelet)
          })
        }
      }

      bindRefreshPauseForPagelet(pagelet)

      const refreshInterval = parseInt(pagelet.attr('data-pagelet-refresh'), 10) * 1000
      const intervalId = setInterval(performRefresh, refreshInterval)
    })
  }

  // ─────────────────────────────────────────────────────────────
  // Lazy Loading Empty Pagelets (concurrency-limited)
  // ─────────────────────────────────────────────────────────────

  const PAGELET_MAX_CONCURRENT = 4
  const pageletQueue = []
  let pageletInFlight = 0

  function drainPageletQueue () {
    while (pageletInFlight < PAGELET_MAX_CONCURRENT && pageletQueue.length > 0) {
      const pagelet = pageletQueue.shift()
      pageletInFlight++
      // eslint-disable-next-line no-loop-func -- the callback shares pageletInFlight on purpose: it counts requests across the whole queue
      pagelet.load(pagelet.attr('data-pagelet-url'), function (_response, status, xhr) {
        pageletInFlight--
        // Turned away as busy (ListingConcurrencyLimit): ask again after Retry-After, as its busy page reloads itself.
        // jQuery's load leaves the placeholders on an error, so they stay until then
        if (status === 'error' && xhr.status === 503) {
          setTimeout(function () {
            pageletQueue.push(pagelet)
            drainPageletQueue()
          }, (parseInt(xhr.getResponseHeader('Retry-After'), 10) || 10) * 1000)
        }
        drainPageletQueue()
      })
    }
  }

  function loadEmptyPagelets () {
    $('[data-pagelet-url]:not([data-pagelet-loaded])').each(function () {
      const pagelet = $(this)
      const hasPlaceholder = pagelet[0].hasAttribute('data-with-placeholder')
      const isEmpty = pagelet.html().length === 0

      if (!isEmpty && !hasPlaceholder) return

      if (hasPlaceholder) {
        pagelet.removeAttr('data-with-placeholder')
      } else {
        const loadingSpinner = '<i class="pagelet-loading bi bi-spin bi-slash-lg"></i>'

        if (pagelet.is('tr')) {
          const $table = pagelet.closest('table')
          const colCount = $table.find('thead th').length ||
            $table.find('tr:first th').length || 1
          pagelet.html('<td colspan="' + colCount + '">' + loadingSpinner + '</td>')
        } else {
          pagelet.html(loadingSpinner)
        }
      }

      pagelet.attr('data-pagelet-loaded', 'true')
      pageletQueue.push(pagelet)
    })
    drainPageletQueue()
  }

  // ─────────────────────────────────────────────────────────────
  // Initialize
  // ─────────────────────────────────────────────────────────────

  $(document).ajaxComplete(function () {
    initPageletRefresh()
    loadEmptyPagelets()
  })

  initPageletRefresh()
  loadEmptyPagelets()
})
