// Forms: selects, placeholders, date pickers, lookups, slugs and short URLs, colour pickers, autosizing textareas,
// and forms that submit themselves

// Date pickers start the week on Monday. Set outside the ready handler so it's in place before any page's own
// flatpickr calls
flatpickr.l10ns.default.firstDayOfWeek = 1
// and in the page's language: names from Ruby's date keys (_dependencies.erb), the rest from js.forms.date_picker. The
// English ordinals (1st, 2nd) stay only in English
flatpickr.localize({
  weekdays: { shorthand: window.translations.date.abbr_day_names, longhand: window.translations.date.day_names },
  months: { shorthand: window.translations.date.abbr_month_names.slice(1), longhand: window.translations.date.month_names.slice(1) },
  hourAriaLabel: t('forms.date_picker.hour'),
  minuteAriaLabel: t('forms.date_picker.minute'),
  yearAriaLabel: t('forms.date_picker.year'),
  monthAriaLabel: t('forms.date_picker.month'),
  toggleTitle: t('forms.date_picker.toggle_title'),
  scrollTitle: t('forms.date_picker.scroll_title'),
  weekAbbreviation: t('forms.date_picker.week'),
  ...(document.documentElement.lang === 'en' ? {} : { ordinal: function () { return '' } })
})

// Select2's messages in the page's language (js.forms.select)
$.fn.select2.defaults.set('language', {
  inputTooShort: function (args) { return t('forms.select.input_too_short', { count: args.minimum - args.input.length }) },
  inputTooLong: function (args) { return t('forms.select.input_too_long', { count: args.input.length - args.maximum }) },
  maximumSelected: function (args) { return t('forms.select.maximum_selected', { count: args.maximum }) },
  noResults: function () { return t('forms.select.no_results') },
  searching: function () { return t('forms.select.searching') },
  loadingMore: function () { return t('forms.select.loading_more') },
  errorLoading: function () { return t('forms.select.error_loading') },
  removeAllItems: function () { return t('forms.select.remove_all_items') },
  removeItem: function () { return t('forms.select.remove_item') },
  search: function () { return t('forms.select.search') }
})

$(function () {
  // A form in a modal (_form_modal.erb) starts at its first field, as one shown in place did
  $(document).on('shown.bs.modal', '.form-modal', function () {
    $(this).find('input:visible, textarea:visible, select:visible').not('[type=hidden]').first().trigger('focus')
  })

  // Scrolling over a focused number field changes its value (1 becomes 0 on a trackpad flick), so let go of the field
  // and scroll the page instead
  $(document).on('wheel', 'input[type=number]:focus', function () {
    $(this).blur()
  })

  // Grey a select while its chosen option is a placeholder: a disabled one, or one marked data-placeholder that can be
  // chosen to clear a filter
  function styleSelectElement (select) {
    $(select).css('color', $(select).find('option:selected').is(':disabled, [data-placeholder]') ? 'var(--bs-secondary-color)' : '')
  }

  onContentLoaded(function () {
    $('select').once('select-style').each(function () {
      styleSelectElement(this)
      $(this).removeClass('select-placeholder')
    })

    $('form.add-placeholders label[for]').once('placeholders').each(function () {
      const input = $(this).next().children().first()
      if (!$(input).attr('placeholder')) { $(input).attr('placeholder', $(this).text().trim()) }
    })

    $('.datepicker').once('flatpickr').flatpickr({
      altInput: true,
      altFormat: 'Y-m-d'
    })
    $('.datetimepicker').once('flatpickr').each(function () {
      const opts = {
        altInput: true,
        altFormat: 'J F Y, H:i',
        enableTime: true,
        time_24hr: true
      }
      const minDate = $(this).data('flatpickr-min-date')
      const maxDate = $(this).data('flatpickr-max-date')
      if (minDate) opts.minDate = minDate
      if (maxDate) opts.maxDate = maxDate
      $(this).flatpickr(opts)

      const linkedEnd = $(this).data('flatpickr-linked-end')
      if (linkedEnd) {
        $(this).on('change', function () {
          const endEl = $(linkedEnd)[0]
          if (endEl && endEl._flatpickr) {
            endEl._flatpickr.set('minDate', this._flatpickr.selectedDates[0])
          }
        })
      }
    })

    $('input.flatpickr-mobile').once('mobile-empty').each(markEmptyDateInput)

    $('select.lookup').once('lookup').each(function () {
      $(this).lookup({
        lookup_url: $(this).attr('data-lookup-url'),
        placeholder: $(this).attr('placeholder'),
        id_param: 'id'
      })
    })

    $('div.slugify input[type=text].shorturl').once('slug').each(function () {
      const slug = $(this)
      const start_length = slug.val().length
      const pos = $.inArray(this, $('input', this.form)) - 1
      const title = $($('input', this.form).get(pos))
      slug.on('focus', function () {
        slug.data('focus', true)
      })
      title.on('keyup', function () {
        if (start_length === 0 && slug.data('focus') !== true) { slug.val(title.val().toLowerCase().replace(/ /g, '-').replace(/[^a-z0-9-]/g, '')) }
      })
    })

    $('.colorpicker').attr('data-coloris', true)
  })

  // On phones Flatpickr shows a native date input; mark it while empty so app.css can hide Chrome's dd/mm/yyyy mask
  function markEmptyDateInput () {
    $(this).toggleClass('flatpickr-mobile-empty', !this.value)
  }
  $(document).on('input change', 'input.flatpickr-mobile', markEmptyDateInput)

  $(document).on('change', 'select', function () {
    styleSelectElement(this)
  })

  // Before the submitOnChange handler below, so the form submits with the other box already unticked
  $(document).on('change', '.either-or input[type="checkbox"]', function () {
    if (this.checked) $('.either-or input[type="checkbox"]').not(this).prop('checked', false)
  })

  // Online isn't near anywhere, so ticking it empties the form's Near, which would tick In person again
  // (near_place_ticks_in_person). Also before the submitOnChange handler
  $(document).on('change', '.either-or input[name="online"]', function () {
    if (this.checked) $(this.form).find('input[name="near"]').val('')
  })

  $(document).on('change', 'form.submitOnChange select, form.submitOnChange .flatpickr-input, form.submitOnChange input[type=checkbox], form.submitOnChange input[type=month]', function () {
    $(this.form).submit()
  })

  // Submit a .typeWatch field's form once typing has paused for half a second
  $(document).on('input', 'input.typeWatch', function () {
    clearTimeout(this.typeWatchTimer)
    this.typeWatchTimer = setTimeout(() => $(this.form).submit(), 500)
  })

  $(document).on('change', 'input[type=file]', function () {
    if (this.files.length > 0 && this.files[0].size > 10e6) {
      alert(t('forms.file_too_large'))
      $(this).val('')
    }
  })

  // A saved short URL's link icon copies the whole address. Editing the slug hides it, as it no longer matches
  $(document).on('click', 'input.shorturl + a', function (e) {
    e.preventDefault()
    const $input = $(this).prev()
    navigator.clipboard.writeText($input.prev('.stem').text() + $input.val())
    const tooltip = bootstrap.Tooltip.getOrCreateInstance(this)
    tooltip.setContent({ '.tooltip-inner': t('forms.copied') })
    tooltip.show()
  })
  $(document).on('keydown', 'input.shorturl', function () {
    $(this).next('a').hide()
  })

  // Coloris opens on any [data-coloris] field, including ones loaded later, so it only needs configuring once
  Coloris({
    alpha: false,
    clearLabel: t('forms.colour_picker.clear_label'),
    closeLabel: t('forms.colour_picker.close_label'),
    a11y: {
      open: t('forms.colour_picker.open'),
      close: t('forms.colour_picker.close'),
      clear: t('forms.colour_picker.clear'),
      marker: t('forms.colour_picker.marker'),
      hueSlider: t('forms.colour_picker.hue_slider'),
      alphaSlider: t('forms.colour_picker.alpha_slider'),
      input: t('forms.colour_picker.input'),
      format: t('forms.colour_picker.format'),
      swatch: t('forms.colour_picker.swatch'),
      instruction: t('forms.colour_picker.instruction')
    }
  })

  // Mark an input while its autocomplete menu is open, so app.css can square its bottom corners onto the menu
  $(document).on('autocompleteopen autocompleteclose', function (e) {
    $(e.target).toggleClass('autocomplete-open', e.type === 'autocompleteopen')
  })
})
