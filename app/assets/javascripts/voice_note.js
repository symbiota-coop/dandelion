/* global $ */

// A button that records a voice note, has it transcribed (POST to its data-voice-note URL) and adds the text to the
// textarea its data-voice-note-target names, for the person to check before they send it. Hidden where the browser
// can't record. While it's waiting for the microphone, recording or transcribing, it can't start another recording.
// While it's recording or transcribing its form can't be sent, which would replace the form and leave the recording
// running with no Stop button. While it's waiting for the microphone the form can still be sent, as the browser may wait
// as long as it likes for an answer: if the microphone is allowed once the form is on its way or has gone, it's let go
// at once. A recording whose form has gone is stopped and never sent to be transcribed
(function () {
  var MAX_MS = 5 * 60 * 1000
  var TYPES = ['audio/webm;codecs=opus', 'audio/webm', 'audio/mp4', 'audio/ogg']
  var EXTENSIONS = { 'audio/webm': 'webm', 'audio/mp4': 'm4a', 'audio/ogg': 'ogg' }

  function supported () {
    return !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia && window.MediaRecorder)
  }

  function recordingType () {
    if (!MediaRecorder.isTypeSupported) return ''
    for (var i = 0; i < TYPES.length; i++) {
      if (MediaRecorder.isTypeSupported(TYPES[i])) return TYPES[i]
    }
    return ''
  }

  function elapsed (ms) {
    var seconds = Math.floor(ms / 1000)
    return Math.floor(seconds / 60) + ':' + String(seconds % 60).padStart(2, '0')
  }

  function setState ($button, state, startedAt) {
    var $icon = $button.find('i')
    var $status = $($button.data('voice-note-status'))
    $button.data('voice-note-state', state)
    $button.prop('disabled', state === 'requesting' || state === 'transcribing')
    $button.closest('form').find('[type=submit]').prop('disabled', state === 'recording' || state === 'transcribing')
    $icon.removeClass('bi-mic bi-stop-fill bi-arrow-repeat bi-spin')
    if (state === 'recording') {
      $icon.addClass('bi-stop-fill')
      $button.attr('aria-label', 'Stop recording')
      $status.text('Recording ' + elapsed(Date.now() - startedAt))
    } else if (state === 'transcribing') {
      $icon.addClass('bi-arrow-repeat bi-spin')
      $button.attr('aria-label', 'Transcribing')
      $status.text('Transcribing…')
    } else if (state === 'requesting') {
      $icon.addClass('bi-mic')
      $button.attr('aria-label', 'Record a voice note')
      $status.text('Waiting for your microphone…')
    } else {
      $icon.addClass('bi-mic')
      $button.attr('aria-label', 'Record a voice note')
      $status.text('')
    }
  }

  function showError ($button, message) {
    setState($button, 'idle')
    $($button.data('voice-note-status')).text(message)
  }

  function attached ($button) {
    return document.body.contains($button[0])
  }

  function transcribe ($button, blob, type) {
    setState($button, 'transcribing')
    var baseType = type.split(';')[0]
    var data = new FormData()
    data.append('audio', new File([blob], 'voice-note.' + (EXTENSIONS[baseType] || 'webm'), { type: baseType }))
    $.ajax({ url: $button.data('voice-note'), method: 'POST', data: data, processData: false, contentType: false, dataType: 'json' }).done(function (response) {
      setState($button, 'idle')
      var textarea = document.querySelector($button.data('voice-note-target'))
      textarea.value = textarea.value.trim() ? textarea.value.trim() + '\n\n' + response.text : response.text
      textarea.dispatchEvent(new Event('input', { bubbles: true }))
      textarea.focus()
    }).fail(function (xhr) {
      showError($button, xhr.status === 422 ? "We couldn't hear anything in that recording. Please try again." : "Sorry, we couldn't transcribe that recording. Please try again, or type instead.")
    })
  }

  function start ($button) {
    setState($button, 'requesting')
    navigator.mediaDevices.getUserMedia({ audio: true }).then(function (stream) {
      // The form was sent while the browser was asking (pagelets.js marks it submitting until its POST is answered)
      if (!attached($button) || $button.closest('form').data('submitting')) {
        stream.getTracks().forEach(function (track) { track.stop() })
        setState($button, 'idle')
        return
      }
      var type = recordingType()
      var recorder = type ? new MediaRecorder(stream, { mimeType: type }) : new MediaRecorder(stream)
      var chunks = []
      var startedAt = Date.now()
      recorder.ondataavailable = function (event) { if (event.data.size) chunks.push(event.data) }
      recorder.onstop = function () {
        clearInterval($button.data('voice-note-timer'))
        stream.getTracks().forEach(function (track) { track.stop() })
        $button.removeData('voice-note-recorder')
        if (!attached($button)) return
        var recordedType = recorder.mimeType || type || 'audio/webm'
        transcribe($button, new Blob(chunks, { type: recordedType }), recordedType)
      }
      recorder.start()
      $button.data('voice-note-recorder', recorder)
      setState($button, 'recording', startedAt)
      $button.data('voice-note-timer', setInterval(function () {
        // The form has gone, between its POST being answered and the pagelet reloading
        if (!attached($button) || Date.now() - startedAt >= MAX_MS) recorder.stop()
        else setState($button, 'recording', startedAt)
      }, 1000))
    }).catch(function () {
      showError($button, 'We need access to your microphone to record a voice note.')
    })
  }

  $(function () {
    if (!supported()) return
    $(document).on('click', '[data-voice-note]', function () {
      var $button = $(this)
      var recorder = $button.data('voice-note-recorder')
      if (recorder) recorder.stop()
      else if ($button.data('voice-note-state') !== 'transcribing') start($button)
    })
    // Buttons start hidden, and show once we know the browser can record
    $('[data-voice-note]').show()
  })
})()
