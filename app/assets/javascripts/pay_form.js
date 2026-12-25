/* global Stripe, gatheringPaymentHandlers */

// The pay forms: people donating to Dandelion (accounts/_pay), organisations contributing (organisations/_pay) and
// gathering members paying what they owe (gatherings/_pay). Configured by the page's #pay-form-config: url, where the
// form posts; stripePk, the Stripe key its checkout is on; gatheringSlug, for a gathering's own payment methods; and
// stripeSetupUrl, for the link that saves a card (#stripe-setup)

// Takes the buyer to the Stripe Checkout session the server made, if it made one
function redirectToStripeCheckout (stripePk, data) {
  if (data && data.session_id) Stripe(stripePk).redirectToCheckout({ sessionId: data.session_id })
}

$(function () {
  const el = document.getElementById('pay-form-config')
  if (!el) return
  const config = JSON.parse(el.textContent || '{}')
  const $form = $('#pay-form')

  // Each payment method's button submits the form with its own hidden payment_method, the others left out
  $form.find('button[data-payment-method]').on('click', function () {
    const method = $(this).attr('data-payment-method')
    $form.find('input[type=hidden][name=payment_method]').attr('disabled', true)
      .filter(function () { return this.value === method }).removeAttr('disabled')
    $(this).attr('data-payment-method-clicked', true)
  })

  $form.on('submit', function () {
    $form.find('button[data-payment-method-clicked] i').show()

    const handlers = config.gatheringSlug
      ? gatheringPaymentHandlers(config)
      : { stripe: function (data) { redirectToStripeCheckout(config.stripePk, data) } }
    const method = $form.find('input[type=hidden][name=payment_method]:not(:disabled)').val() || 'stripe'

    $.post(config.url, $(this).serializeObject(), function (data) {
      if (handlers[method]) handlers[method](data)
    }).fail(function () {
      $form.hide()
    }).always(function () {
      $form.css('opacity', 1)
    })

    return false
  })

  $('#stripe-setup').on('click', function () {
    $.post(config.stripeSetupUrl, {}, function (data) {
      redirectToStripeCheckout(config.stripePk, data)
    })
  })
})
