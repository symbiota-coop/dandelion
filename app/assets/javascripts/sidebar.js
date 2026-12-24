$(function () {
  const isMobile = /Android|webOS|iPhone|iPad|iPod|BlackBerry|IEMobile|Opera Mini/i.test(navigator.userAgent)

  const desktop = window.matchMedia('(min-width: 768px)')

  // Minified only applies on desktop; on mobile the sidebar is a full-width offcanvas
  function sidebarMinified () {
    return desktop.matches && $('#page-container').hasClass('page-sidebar-minified')
  }

  // Expanded, a group's link slides its submenu open or shut, one open at a time. jQuery's slide rather than
  // Bootstrap's collapse, so clicking again mid-slide reverses it at once (Bootstrap ignores clicks until it's done)
  function slideSubMenu ($menu, open) {
    $menu.data('open', open).siblings('a').attr('aria-expanded', open)
    $menu.stop()[open ? 'slideDown' : 'slideUp'](175, function () {
      // Hand back to the collapse/show classes, which the minified sidebar's CSS relies on, dropping the
      // inline sizes an interrupted slide leaves behind
      $menu.toggleClass('show', open).removeAttr('style')
    })
  }

  $('#sidebar').on('click', '.nav > li.has-sub > a', function (e) {
    if (sidebarMinified()) return // a Bootstrap dropdown then
    e.preventDefault()
    const $menu = $(this).siblings('.sub-menu')
    const open = !($menu.data('open') ?? $menu.hasClass('show'))
    if (open) {
      $('#sidebar .nav > li.has-sub > .sub-menu').not($menu).each(function () {
        if ($(this).data('open') ?? $(this).hasClass('show')) slideSubMenu($(this), false)
      })
    }
    slideSubMenu($menu, open)
  })

  // While minified, a group's link toggles a Bootstrap dropdown to its right instead, filled from its submenu
  const $groupLinks = $('#sidebar .nav > li.has-sub > a')
  $groupLinks.closest('li').addClass('dropend').append('<ul class="dropdown-menu sidebar-dropdown"></ul>')
  // Fixed, so the menu isn't clipped by the sidebar's scroll container
  $groupLinks.attr('data-bs-popper-config', '{"strategy":"fixed"}')

  // Shut before it's disposed, as disposing leaves an open menu on the page with nothing to shut it (toggling the
  // sidebar's size would otherwise leave a group's menu floating beside the expanded sidebar)
  function disposeDropdown (el) {
    const dropdown = bootstrap.Dropdown.getInstance(el)
    if (!dropdown) return
    dropdown.hide()
    dropdown.dispose()
  }

  function syncGroupToggles () {
    $groupLinks.each(function () { disposeDropdown(this) })
    if (sidebarMinified()) {
      $groupLinks.attr('data-bs-toggle', 'dropdown')
    } else {
      $groupLinks.removeAttr('data-bs-toggle')
    }
    // The account menu and More (_nav_bottom.erb) open upwards, but while minified to the right like the groups, their
    // foot level with their icon. Bootstrap reads the config when it makes the dropdown, so drop any it's made
    $('#sidebar-account, #sidebar-more').each(function () {
      disposeDropdown(this)
      $(this).attr('data-bs-popper-config', JSON.stringify(sidebarMinified() ? { strategy: 'fixed', placement: 'right-end' } : { strategy: 'fixed' }))
    })
  }
  syncGroupToggles()
  desktop.addEventListener('change', syncGroupToggles)

  // More's language item opens the other languages in a menu to its right, its foot level with the item: a Bootstrap
  // popover built like confirm.js's (no arrow, 4px off), styled as a dropdown menu. Handled on the sidebar, not the
  // document, so stopping the click keeps Bootstrap from closing the More menu
  $('#sidebar').on('click', '.sidebar-languages-toggle', function (e) {
    e.stopPropagation()
    let popover = bootstrap.Popover.getInstance(this)
    if (!popover) {
      const $list = $('<div></div>')
      $(this).siblings('.sidebar-languages-list').find('a').each(function () {
        $list.append($(this).clone())
      })
      popover = new bootstrap.Popover(this, {
        content: $list[0],
        html: true,
        template: '<div class="popover" role="dialog"><div class="popover-body"></div></div>',
        sanitize: false,
        trigger: 'manual',
        placement: 'right',
        // Its foot level with the item, and never flipped over the More menu
        fallbackPlacements: ['right'],
        popperConfig: function (config) { return { ...config, placement: 'right-end' } },
        container: 'body',
        // The sidebar would otherwise be its boundary, with no room to its right, so it would flip over the menu
        boundary: document.body,
        customClass: 'languages-popover',
        offset: [0, 4]
      })
    }
    const open = $(this).attr('aria-expanded') !== 'true'
    $(this).attr('aria-expanded', open)
    popover[open ? 'show' : 'hide']()
  })

  // It shuts with the More menu, as clicking outside the menu (or on a language, which posts) shuts that
  $('#sidebar').on('hide.bs.dropdown', function () {
    $(this).find('.sidebar-languages-toggle[aria-expanded="true"]').each(function () {
      $(this).attr('aria-expanded', false)
      bootstrap.Popover.getInstance(this)?.hide()
    })
  })

  // On the mobile sheet, which sheets.js copies the item into, the languages open in place instead. The sheet is usually
  // full height, so they'd open below its fold: it scrolls with them as they slide open, keeping their foot in view
  $('#nav-dropdown-sheet').on('click', '.sidebar-languages-toggle', function () {
    const open = $(this).attr('aria-expanded') !== 'true'
    const $list = $(this).attr('aria-expanded', open).siblings('.sidebar-languages-list')
    if (!open) return $list.stop(true).slideUp(175)
    $list.stop(true).slideDown({
      duration: 175,
      progress: function () { this.scrollIntoView({ block: 'nearest' }) }
    })
  })

  $('#sidebar').on('show.bs.dropdown', 'li.has-sub', function () {
    const $li = $(this)
    $li.children('.sidebar-dropdown').html($li.children('.sub-menu').html()).find('a').addClass('dropdown-item')
  })

  // On mobile the sidebar is a Bootstrap offcanvas, and the menu button turns into a cross while it's open
  $('#sidebar').on('show.bs.offcanvas hide.bs.offcanvas', function (e) {
    $('.navbar-toggler').toggleClass('active', e.type === 'show')
  })

  $('[data-click="sidebar-minify"]').on('click', function (e) {
    e.preventDefault()
    $('#page-container').toggleClass('page-sidebar-minified')
    syncGroupToggles()
  })

  // Remember sidebar scroll position
  if (!isMobile) {
    // Restored by an inline script in application.erb, before first paint
    $('.sidebar .sidebar-scroll').on('scroll', function () {
      try {
        localStorage.setItem('sidebarScrollPosition', $(this).scrollTop())
      } catch {
        // storage unavailable
      }
    })
  }

  // A wide table (.table-sticky) hides the sidebar as soon as its first column reaches it when scrolling sideways
  let sidebarHiddenByTable = false
  $(window).on('scroll', function () {
    const $table = $('.table-sticky').first()
    if (!$table.length) return
    // Below md the sidebar is an offcanvas for the mobile nav, so leave it alone
    const hide = desktop.matches && $table.offset().left - $(window).scrollLeft() < $('#sidebar').outerWidth()
    if (hide === sidebarHiddenByTable) return
    sidebarHiddenByTable = hide
    const $sidebar = $('#sidebar').stop(true, true)
    if (hide) $sidebar.fadeOut(150)
    // Clear fadeIn's inline display, which would otherwise hold the mobile offcanvas open
    else if (desktop.matches) $sidebar.fadeIn(150, function () { $sidebar.css('display', '') })
    else $sidebar.css('display', '')
  })

  // Close the sidebar as the user leaves the page, so it isn't open when they press back
  $(window).on('beforeunload', function () {
    const sidebar = bootstrap.Offcanvas.getInstance('#sidebar')
    if (sidebar) sidebar.hide()
  })
})
