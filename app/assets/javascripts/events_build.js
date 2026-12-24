/* global introJs, google, initQuestionsPreview */

$(function () {
  const config = (function () {
    try {
      const el = document.getElementById('events-build-config')
      if (el) { return JSON.parse(el.textContent || '{}') }
    } catch { }
    return (window.eventsBuildConfig || {})
  })()

  // Intro tour on new org creation
  if (config.showIntro && $(window).width() > 992) {
    if (typeof introJs !== 'undefined') {
      introJs.tour().setOptions({
        steps: [{
          title: t('events_build.great_job'),
          intro: t('events_build.create_first_event')
        }]
      }).start()
    }
  }

  // Takes up (slots): the select picks 0, 1 or 2 places; Other shows the number field beside it, which is what's submitted
  $(document).on('change', '.slots-choice', function () {
    const $number = $(this).siblings('.slots-other')
    if (this.value === 'other') {
      $number.show().trigger('focus').trigger('select')
    } else {
      $number.hide().val(this.value)
    }
  })

  // The other way round, for rows filled in by script (a restored draft): pick the choice matching the number, or Other
  function syncSlotsChoice ($scope) {
    $scope.find('.slots-choice').each(function () {
      const $choice = $(this)
      const $number = $choice.siblings('.slots-other')
      const value = String($number.val()).trim()
      const matches = $choice.find('option').filter(function () { return this.value === value && value !== 'other' })
      if (matches.length) {
        $choice.val(value)
        $number.hide()
      } else {
        $choice.val('other')
        $number.show()
      }
    })
  }

  function fieldPresent (value) {
    return value !== undefined && value !== null && value !== ''
  }

  function nestedAttributeList (value) {
    if (!value) return []
    if (Array.isArray(value)) return value
    if (typeof value === 'object') {
      return Object.keys(value).sort(function (a, b) {
        return Number(a) - Number(b)
      }).map(function (key) { return value[key] })
    }
    return []
  }

  function checkboxChecked (value) {
    if (Array.isArray(value)) return value.some(checkboxChecked)
    return value === true || value === '1' || value === 'on' || value === 'true'
  }

  function nestedAttrsPresent (attrs, fields) {
    if (!attrs || checkboxChecked(attrs._destroy)) return false
    return fields.some(function (field) { return fieldPresent(attrs[field]) })
  }

  function setDraftFieldValue ($el, value) {
    $el.each(function () {
      const $field = $(this)
      if ($field.is(':checkbox')) {
        $field.prop('checked', checkboxChecked(value))
        return
      }
      if ($field.attr('type') === 'hidden' && $el.filter(':checkbox').length) return
      if (Array.isArray(value) || !fieldPresent(value) || typeof value === 'object') return
      $field.val(value)
    })
  }

  function nextNestedIndex ($container, rowSelector) {
    let max = -1
    $container.find(rowSelector).each(function () {
      const name = $(this).find('[name]').first().attr('name') || ''
      const match = name.match(/\[(\d+)\]/)
      if (match) max = Math.max(max, Number(match[1]))
    })
    return max + 1
  }

  function initDatetimepickers ($scope) {
    $scope.find('.datetimepicker').once('flatpickr').each(function () {
      if (this._flatpickr) return
      $(this).flatpickr({
        altInput: true,
        altFormat: 'J F Y, H:i',
        enableTime: true,
        time_24hr: true
      })
    })
  }

  function addNestedFromTemplate (options) {
    const $container = $(options.containerSelector)
    const template = document.getElementById(options.templateId)
    if (!$container.length || !template) return null

    const index = nextNestedIndex($container, options.rowSelector)
    const clone = $(template.content.cloneNode(true))
    const $row = clone.find(options.rowSelector)
    const attrs = options.attrs || {}

    $row.find('[data-field]').each(function () {
      const field = $(this).data('field')
      $(this).attr('name', options.namePrefix + '[' + index + '][' + field + ']')
      $(this).attr('id', options.idPrefix + index + '_' + field)
      if (Object.prototype.hasOwnProperty.call(attrs, field)) {
        setDraftFieldValue($(this), attrs[field])
      }
    })

    syncSlotsChoice($row)
    $row.appendTo($container)

    if (typeof $.currencySymbol !== 'undefined') {
      $row.find('.money-symbol').text($.currencySymbol($('#event_currency').val()))
    }
    initDatetimepickers($row)
    return $row
  }

  const nestedCollections = {
    ticket_types: {
      key: 'ticket_types_attributes',
      fields: ['name', 'description', 'price', 'quantity', 'price_or_range'],
      templateId: 'ticket_type_template',
      containerSelector: '#ticket_types',
      namePrefix: 'event[ticket_types_attributes]',
      idPrefix: 'event_ticket_types_attributes_',
      rowSelector: '.ticket_type'
    },
    ticket_groups: {
      key: 'ticket_groups_attributes',
      fields: ['name', 'capacity'],
      templateId: 'ticket_group_template',
      containerSelector: '#ticket_groups',
      namePrefix: 'event[ticket_groups_attributes]',
      idPrefix: 'event_ticket_groups_attributes_',
      rowSelector: '.ticket_group',
      afterAdd: function () { $('#ticket_groups_save').show() }
    }
  }

  function addNestedCollection (collection, attrs) {
    if (collection.afterAdd) collection.afterAdd()
    return addNestedFromTemplate($.extend({ attrs: attrs }, collection))
  }

  function updateDraftId (draftId) {
    if (!draftId) return
    config.draftId = draftId
    $('#draft_id').val(draftId)
    try {
      const url = new URL(window.location.href)
      url.searchParams.set('draft_id', draftId)
      if (config.organisationId && !url.searchParams.get('organisation_id')) {
        url.searchParams.set('organisation_id', config.organisationId)
      }
      window.history.replaceState({}, '', url)
    } catch { }
  }

  $('#ticket_types_add').on('click', function () {
    addNestedCollection(nestedCollections.ticket_types)
  })

  $('#ticket_groups_add').on('click', function () {
    addNestedCollection(nestedCollections.ticket_groups)
  })

  // Load draft into form fields (including datetime, wysiwyg, ticket types and groups)
  if (config.draft) {
    const draft = config.draft
    const form = $('#build-event')[0]

    $.each(draft, function (key, value) {
      if (value && typeof value === 'object' && !Array.isArray(value)) return
      const $fields = $(form).find('[name="event[' + key + ']"]')
      if (!$fields.length) return
      setDraftFieldValue($fields, value)
    })

    $.each(nestedCollections, function (_, collection) {
      nestedAttributeList(draft[collection.key]).forEach(function (attrs) {
        if (nestedAttrsPresent(attrs, collection.fields)) addNestedCollection(collection, attrs)
      })
    })

    initDatetimepickers($(form))

    // Set CKEditor content when editors report readiness.
    const hydratedEditors = new WeakSet()
    const applyDraftToEditor = function (editorInstance) {
      if (!editorInstance || hydratedEditors.has(editorInstance) || !editorInstance.sourceElement) return
      const name = editorInstance.sourceElement.getAttribute('name')
      if (!name) return
      const match = name.match(/event\[(.+)\]/)
      const key = match && match[1]
      const html = key && draft[key]
      if (!html) return
      hydratedEditors.add(editorInstance)
      editorInstance.setData(html)
    }
    $(form).find('textarea.wysiwyg').each(function () {
      applyDraftToEditor(this.ckeditorInstance)
    })
    $(form).on('wysiwyg:ready', function (event) {
      const originalEvent = event.originalEvent
      if (!originalEvent || !originalEvent.detail) return
      applyDraftToEditor(originalEvent.detail.editor)
    })
  }

  // Autosave draft + Next buttons on new record
  if (config.newRecord) {
    const saveDraft = function () {
      if ($('#event_name').val().length === 0) return
      $.post('/events/draft', $('#build-event').serializeObject(), function (data) {
        if (data && data.draft_id) updateDraftId(data.draft_id)
      }, 'json')
    }
    const draftInterval = setInterval(saveDraft, 10 * 1000)
    $('#build-event').on('submit', function () {
      clearInterval(draftInterval)
    })

    // Next on every tab but the last, and Create event from the Tickets tab on, as the tabs after it are optional. With
    // revenue sharing it's only on the last tab, Revenue, as the event may need a revenue sharer
    const $tabs = $('#event-build-nav a[data-bs-toggle="tab"]')
    const ticketsIndex = $tabs.index($('#event-build-nav a[href="#tab-tickets"]'))
    const activeIndex = function () { return $tabs.index($tabs.filter('.active')) }
    const $next = $('<a href="javascript:;" class="next btn btn-primary">' + t('events_build.next') + '</a>')
      .on('click', function () { $tabs.eq(activeIndex() + 1).tab('show') })
      .prependTo('#build-event-buttons')
    const $create = $('#build-event-create')
    const updateButtons = function () {
      const index = activeIndex()
      const last = index === $tabs.length - 1
      const canCreate = last || (index >= ticketsIndex && !config.revenueSharingEnabled)
      // Create event is the main button only once there's no Next. Its class changes while it's hidden (reading
      // offsetWidth applies that), or the button would fade from one colour to the other
      $create.hide().find('button').toggleClass('btn-primary', last).toggleClass('btn-secondary', !last)
      void $create[0].offsetWidth
      $create.toggle(canCreate)
      $('#build-event-optional').toggle(canCreate && !last)
      $next.toggle(!last)
    }
    $tabs.on('shown.bs.tab', updateButtons)
    updateButtons()
  }

  $('label[for$="_email_greeting"], label[for$="_email_body"]').hide()

  // Validate on tab change
  $('#event-build-nav a[data-bs-toggle="tab"]').on('show.bs.tab', function (e) {
    const form = $('#event-build-nav').closest('form')[0]
    if (form.reportValidity()) {
      // continue
    } else {
      e.preventDefault()
      $(window).scrollTop($(form).find(':invalid').first().offset().top - fixedHeaderHeight() - 36)
      $(form).find(':invalid').first().focus()
    }
  })

  $('#event-build-nav a[data-bs-toggle="tab"]').on('shown.bs.tab', function () {
    window.scrollTo(0, 0)
  })

  $('#show-page-image a').on('click', function () {
    $('#show-page-image').hide()
    $('#page-image-fields').show()
  })

  $('#event_evergreen').on('change', function () {
    if ($(this).is(':checked')) {
      $(this).closest('.form-check').parent().show()
      $('#time-fields, .evergreen-hide').hide()
      $('#event_start_time, #event_end_time, #event_location').removeAttr('required')
      $('#event_location').val('')
        ;['#event_start_time', '#event_end_time'].forEach(function (sel) {
          const el = document.querySelector(sel)
          if (el && el._flatpickr) el._flatpickr.clear()
        })
    } else {
      $('#time-fields, .evergreen-hide').show()
    }
  }).change()

  // Timezone hint (start_time <small> matches gem: sibling of hidden #event_start_time inside the field wrapper)
  if (config.timeZoneSuffix) {
    $('#event_start_time, #event_end_time').siblings('small').text(config.timeZoneSuffix)
  }

  const $evergreen = $('#event_evergreen')
  if (!$evergreen.is(':checked')) {
    const $startSmall = $('#event_start_time').siblings('small')
    $('<a href="javascript:;" class="mt-1">' + t('events_build.mark_evergreen') + '</a>')
      .insertAfter($startSmall)
      .on('click', function () {
        $(this).hide()
        $evergreen.prop('checked', true).trigger('change')
      })
  }

  placeAutocomplete('#event_location')

  // Ensure end_time can't be before start_time
  $('#event_start_time').on('change', function () {
    const startPicker = $('#event_start_time')[0]._flatpickr
    const endPicker = $('#event_end_time')[0]._flatpickr
    if (startPicker && endPicker) {
      endPicker.set('minDate', startPicker.selectedDates[0])
    }
  })

  // Image validation and hints
  $('#event_image').on('change', function () {
    const fileUpload = this
    const reader = new FileReader()

    reader.readAsDataURL(fileUpload.files[0])
    reader.onload = function (e) {
      const image = new Image()
      image.src = e.target.result
      image.onload = function () {
        const height = this.height
        const width = this.width

        if (width < 992) {
          alert(t('events_build.image_too_narrow'))
          $(fileUpload).val('')
        }
        if (width > 7680) {
          alert(t('events_build.image_too_wide'))
          $(fileUpload).val('')
        }
        if (height > width) {
          alert(t('events_build.image_not_landscape'))
          $(fileUpload).val('')
        }

        if (config.imageRequiredWidth) {
          if (width !== config.imageRequiredWidth) {
            alert(t('events_build.image_required_width', { width: config.imageRequiredWidth }))
            $(fileUpload).val('')
          }
        }
        if (config.imageRequiredHeight) {
          if (height !== config.imageRequiredHeight) {
            alert(t('events_build.image_required_height', { height: config.imageRequiredHeight }))
            $(fileUpload).val('')
          }
        }
      }
    }
  })

  if (config.imageRequiredWidth || config.imageRequiredHeight) {
    const $small = $('label[for="event_image"]').parent().find('small')
    if (config.imageRequiredWidth && config.imageRequiredHeight) {
      $small.text(t('events_build.required_dimensions', { width: config.imageRequiredWidth, height: config.imageRequiredHeight }))
    } else if (config.imageRequiredWidth) {
      $small.text(t('events_build.must_be_wide', { width: config.imageRequiredWidth }))
    } else if (config.imageRequiredHeight) {
      $small.text(t('events_build.must_be_high', { height: config.imageRequiredHeight }))
    }
  }

  $('#event_currency').on('change', function () {
    if (typeof $.currencySymbol !== 'undefined') {
      $('.money-symbol').text($.currencySymbol($(this).val()))
    }
  })

  $('#event_suggested_donation').on('keyup', function () {
    if ($(this).val().length > 0) $('#donation-options').show()
    else $('#donation-options').hide()
  }).keyup()

  if (!config.isOrgAdmin) {
    $('input[name="event[featured]"]').prop('disabled', true)
    $('input[name="event[show_emails]"]').prop('disabled', true)
  }

  // Revenue share UI if Stripe connected
  if (config.revenueSharingEnabled) {
    $('#event_revenue_sharer_id').on('change', function () {
      if ($(this).val()) {
        $('#revenue-share').show()
        $('#event_profit_share_to_organiser').val(0)
        $('label[for="event_profit_share_to_organiser"]').parent().hide()
        $('#event_profit_share_to_coordinator, #event_profit_share_to_category_steward, #event_profit_share_to_social_media, #event_profit_share_to_organisation').parent().find('.input-group-text').text('/' + (100 - $('#event_revenue_share_to_revenue_sharer').val()))
      } else {
        $('#revenue-share').hide()
        $('label[for="event_profit_share_to_organiser"]').parent().show()
        $('#event_profit_share_to_coordinator, #event_profit_share_to_category_steward, #event_profit_share_to_social_media, #event_profit_share_to_organisation').parent().find('.input-group-text').text('%')
      }
    }).change()

    $('#event_revenue_share_to_revenue_sharer').on('change', function () {
      if ($('#event_revenue_sharer_id').val()) {
        $('#event_profit_share_to_coordinator, #event_profit_share_to_category_steward, #event_profit_share_to_social_media, #event_profit_share_to_organisation').parent().find('.input-group-text').text('/' + (100 - $('#event_revenue_share_to_revenue_sharer').val()))
      }
    }).change()

    $('#event_revenue_share_to_revenue_sharer, #event_profit_share_to_organiser, #event_profit_share_to_coordinator, #event_profit_share_to_category_steward, #event_profit_share_to_social_media, #event_profit_share_to_organisation')
      .wrap('<div class="input-group" style="width: 10em"></div>')
      .after('<span class="input-group-text">%</span>')
      .on('change', function () {
        const sum = $.map($('#event_revenue_share_to_revenue_sharer, #event_profit_share_to_organiser, #event_profit_share_to_coordinator, #event_profit_share_to_category_steward, #event_profit_share_to_social_media'), function (el) {
          return parseInt($(el).val()) || 0
        }).reduce(function (a, b) { return a + b })
        const remaining = 100 - sum
        $('#event_profit_share_to_organisation').val(remaining)
      }).change()
  }

  // Prevent double-submit
  $('#build-event').on('submit', function () {
    $(this).find('button[type=submit]').prop('disabled', true)
  })

  if (config.eventSlug) {
    initQuestionsPreview('#event_questions', '/e/' + config.eventSlug + '/questions')
    initQuestionsPreview('#event_feedback_questions', '/e/' + config.eventSlug + '/feedback_questions')
  }
})
