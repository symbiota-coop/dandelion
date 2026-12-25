/* global $, marked, DOMPurify */

(function () {
  const TICK_MS = 30
  const TIMEOUT_MS = 120000
  const VERB_MS = 3000
  const FADE_MS = 1000
  // https://gist.github.com/TeamDman/c7ef26ca8f2b64b2770681438a65e830
  const VERBS = [
    'Accomplishing', 'Actioning', 'Actualizing', 'Architecting', 'Baking', 'Beaming', "Beboppin'",
    'Befuddling', 'Billowing', 'Blanching', 'Bloviating', 'Boogieing', 'Boondoggling', 'Booping',
    'Bootstrapping', 'Brewing', 'Bunning', 'Burrowing', 'Calculating', 'Canoodling', 'Caramelizing',
    'Cascading', 'Catapulting', 'Cerebrating', 'Channeling', 'Channelling', 'Choreographing', 'Churning',
    'Clauding', 'Coalescing', 'Cogitating', 'Combobulating', 'Composing', 'Computing', 'Concocting',
    'Considering', 'Contemplating', 'Cooking', 'Crafting', 'Creating', 'Crunching', 'Crystallizing',
    'Cultivating', 'Deciphering', 'Deliberating', 'Determining', 'Dilly-dallying', 'Discombobulating',
    'Doing', 'Doodling', 'Drizzling', 'Ebbing', 'Effecting', 'Elucidating', 'Embellishing', 'Enchanting',
    'Envisioning', 'Evaporating', 'Fermenting', 'Fiddle-faddling', 'Finagling', 'Flambéing',
    'Flibbertigibbeting', 'Flowing', 'Flummoxing', 'Fluttering', 'Forging', 'Forming', 'Frolicking',
    'Frosting', 'Gallivanting', 'Galloping', 'Garnishing', 'Generating', 'Gesticulating', 'Germinating',
    'Gitifying', 'Grooving', 'Gusting', 'Harmonizing', 'Hashing', 'Hatching', 'Herding', 'Honking',
    'Hullaballooing', 'Hyperspacing', 'Ideating', 'Imagining', 'Improvising', 'Incubating', 'Inferring',
    'Infusing', 'Ionizing', 'Jitterbugging', 'Julienning', 'Kneading', 'Leavening', 'Levitating',
    'Lollygagging', 'Manifesting', 'Marinating', 'Meandering', 'Metamorphosing', 'Misting', 'Moonwalking',
    'Moseying', 'Mulling', 'Mustering', 'Musing', 'Nebulizing', 'Nesting', 'Newspapering', 'Noodling',
    'Nucleating', 'Orbiting', 'Orchestrating', 'Osmosing', 'Perambulating', 'Percolating', 'Perusing',
    'Philosophising', 'Photosynthesizing', 'Pollinating', 'Pondering', 'Pontificating', 'Pouncing',
    'Precipitating', 'Prestidigitating', 'Processing', 'Proofing', 'Propagating', 'Puttering', 'Puzzling',
    'Quantumizing', 'Razzle-dazzling', 'Razzmatazzing', 'Recombobulating', 'Reticulating', 'Roosting',
    'Ruminating', 'Sautéing', 'Scampering', 'Schlepping', 'Scurrying', 'Seasoning', 'Shenaniganing',
    'Shimmying', 'Simmering', 'Skedaddling', 'Sketching', 'Slithering', 'Smooshing', 'Sock-hopping',
    'Spelunking', 'Spinning', 'Sprouting', 'Stewing', 'Sublimating', 'Swirling', 'Swooping', 'Symbioting',
    'Synthesizing', 'Tempering', 'Thinking', 'Thundering', 'Tinkering', 'Tomfoolering', 'Topsy-turvying',
    'Transfiguring', 'Transmuting', 'Twisting', 'Undulating', 'Unfurling', 'Unravelling', 'Vibing',
    'Waddling', 'Wandering', 'Warping', 'Whatchamacalliting', 'Whirlpooling', 'Whirring', 'Whisking',
    'Wibbling', 'Working', 'Wrangling', 'Zesting', 'Zigzagging'
  ]
  const REPO = 'symbiota-coop/dandelion'
  const HOST = 'https://deepwiki.com'
  const WIKI_URL = HOST + '/' + REPO
  const USER_FOCUS = 'This question is from a Dandelion organiser or attendee using the product, not a developer reading the code. Answer in product terms: what to click and what happens. Never mention file names, file paths, partials, models, routes, helpers, class names, or line numbers. Do not include a Notes section. Do not include a "Wiki pages you might want to explore" section.'

  const root = document.getElementById('deepwiki-answer')
  if (!root) return

  const MCP_URL = root.getAttribute('data-deepwiki-mcp') || 'https://mcp.deepwiki.com/mcp'
  const question = (root.getAttribute('data-deepwiki-question') || '').trim()
  if (!question) return

  const reduceMotion = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches
  let targetHtml = ''
  let targetChars = 0
  let shownChars = 0
  let done = false
  let failed = false
  let tickTimer = null
  let timeoutTimer = null
  let verbTimer = null
  let fadeTimer = null

  function textLength (el) {
    return el ? (el.textContent || '').length : 0
  }

  function parseHtml (html) {
    const div = document.createElement('div')
    div.innerHTML = html || ''
    return div
  }

  function eachChild (node, fn) {
    const children = Array.prototype.slice.call(node.childNodes)
    for (let i = 0; i < children.length; i++) fn(children[i])
  }

  function htmlTextLength (html) {
    return textLength(parseHtml(html))
  }

  function htmlUpTo (html, maxChars) {
    const div = parseHtml(html)
    let left = maxChars

    const walk = function (node) {
      if (left <= 0) {
        if (node.parentNode) node.parentNode.removeChild(node)
        return
      }
      if (node.nodeType === 3) {
        if (node.data.length > left) node.data = node.data.slice(0, left)
        left -= node.data.length
        return
      }
      if (node.nodeType === 1) eachChild(node, walk)
    }

    eachChild(div, walk)
    return div.innerHTML
  }

  function sourceUrl () {
    return $('#deepwiki-source a').attr('href') || WIKI_URL
  }

  function setSourceUrl (href) {
    if (!href) return
    $('#deepwiki-source a').attr('href', href)
  }

  function cacheKey () {
    return 'deepwiki:' + question
  }

  function readCache () {
    try {
      const raw = window.sessionStorage.getItem(cacheKey())
      return raw ? JSON.parse(raw) : null
    } catch {
      return null
    }
  }

  function writeCache (data) {
    try {
      window.sessionStorage.setItem(cacheKey(), JSON.stringify(data))
    } catch {}
  }

  function separateLists (markdown) {
    return markdown.split(/(```[\s\S]*?```)/).map(function (part) {
      if (part.slice(0, 3) === '```') return part
      return part.replace(/^(?!\s*(?:[-*+]|\d+\.)\s)(\S.*)\n(?=\s*(?:[-*+]|\d+\.)\s)/gm, '$1\n\n')
    }).join('')
  }

  function cleanMarkdown (markdown) {
    return separateLists(
      markdown
        .replace(/^\s*## Answer\s*/i, '')
        .replace(/\n*Wiki pages you might want to explore:[\s\S]*$/i, '')
        .replace(/\n*View this search on DeepWiki:\s*https:\/\/deepwiki\.com\/search\/\S+/i, '')
        .replace(/\]\(\/wiki\/([^)#]+)(?:#([^)]+))?\)/g, function (_, path, hash) {
          return '](' + HOST + '/' + path + (hash ? '/' + hash : '') + ')'
        })
        .replace(new RegExp('\\]\\(/' + REPO.split('/')[0] + '/', 'g'), '](' + HOST + '/' + REPO.split('/')[0] + '/')
        .replace(new RegExp('\\[([^\\]]+?) \\(' + REPO.replace('/', '\\/') + '\\)\\]', 'g'), '[$1]')
        .replace(/ +([.,;:])/g, '$1')
        .trim()
    )
  }

  function extractSourceUrl (text) {
    const match = String(text || '').match(/View this search on DeepWiki:\s*(https:\/\/deepwiki\.com\/search\/[^\s]+)/i)
    return match ? match[1] : ''
  }

  function answerHtml (markdown) {
    if (!markdown || !window.marked || !window.DOMPurify) return ''

    const html = marked.parse(markdown, { gfm: true })
    const clean = DOMPurify.sanitize(html, { ADD_ATTR: ['target'] })
    const div = parseHtml(clean)

    Array.prototype.forEach.call(div.querySelectorAll('table'), function (table) {
      table.className = ['table', 'table-bordered', table.className].filter(Boolean).join(' ')
      const wrap = document.createElement('div')
      wrap.className = 'doc-table-wrap'
      table.parentNode.insertBefore(wrap, table)
      wrap.appendChild(table)
    })
    Array.prototype.forEach.call(div.querySelectorAll('a[href]'), function (a) {
      const href = a.getAttribute('href') || ''
      if (/^https?:\/\//i.test(href)) {
        a.setAttribute('target', '_blank')
        a.setAttribute('rel', 'noopener noreferrer')
      }
    })
    return div.innerHTML
  }

  function parseSse (text) {
    const blocks = []
    let current = []
    String(text || '').split(/\r?\n/).forEach(function (line) {
      if (line.indexOf('data:') === 0) current.push(line.replace(/^data:\s?/, ''))
      else if (!line && current.length) {
        blocks.push(current.join('\n'))
        current = []
      }
    })
    if (current.length) blocks.push(current.join('\n'))
    if (!blocks.length) return JSON.parse(text)
    return JSON.parse(blocks[blocks.length - 1])
  }

  function mcpText (payload) {
    if (payload.error) throw new Error(payload.error.message || 'DeepWiki error')
    const result = payload.result || {}
    if (result.isError) throw new Error('DeepWiki error')
    const content = result.content
    if (Array.isArray(content)) {
      return content.map(function (item) {
        return item && item.type === 'text' ? item.text : ''
      }).join('')
    }
    if (result.structuredContent && result.structuredContent.result) return result.structuredContent.result
    return ''
  }

  function pickVerb (current) {
    let verb
    do {
      verb = VERBS[Math.floor(Math.random() * VERBS.length)] + '...'
    } while (VERBS.length > 1 && verb === current)
    return verb
  }

  function stopVerbs () {
    if (verbTimer) window.clearInterval(verbTimer)
    if (fadeTimer) window.clearTimeout(fadeTimer)
    verbTimer = null
    fadeTimer = null
  }

  function startVerbs () {
    const el = root.querySelector('.docs-ask-status-word')
    if (!el) return
    el.textContent = pickVerb(el.textContent)
    if (reduceMotion) return
    verbTimer = window.setInterval(function () {
      el.classList.add('is-fading')
      fadeTimer = window.setTimeout(function () {
        if (!el.parentNode) return
        el.textContent = pickVerb(el.textContent)
        el.classList.remove('is-fading')
      }, FADE_MS)
    }, VERB_MS)
  }

  function render () {
    if (failed) {
      stopVerbs()
      const href = sourceUrl()
      root.innerHTML = '<div class="alert alert-danger">' + t('docs_ask.failed_html', { href: href }) + '</div>'
      return
    }
    if (!targetHtml) return

    stopVerbs()
    const html = (done && shownChars >= targetChars) || reduceMotion ? targetHtml : htmlUpTo(targetHtml, shownChars)
    root.innerHTML = '<div class="docs-deepwiki-answer">' + html + '</div>'
  }

  function step () {
    if (failed) return
    if (shownChars < targetChars) {
      const behind = targetChars - shownChars
      const jump = reduceMotion ? behind : (behind > 400 ? 28 : behind > 80 ? 10 : 3)
      shownChars = Math.min(targetChars, shownChars + jump)
      render()
    } else if (done) {
      render()
      stop()
    }
  }

  function fail () {
    if (done) return
    failed = true
    render()
    stop()
  }

  function finish (html, href) {
    targetHtml = html
    targetChars = htmlTextLength(targetHtml)
    if (reduceMotion) shownChars = targetChars
    setSourceUrl(href)
    done = true
    if (targetHtml) render()
    else stop()
  }

  function stop () {
    if (tickTimer) window.clearInterval(tickTimer)
    if (timeoutTimer) window.clearTimeout(timeoutTimer)
    tickTimer = null
    timeoutTimer = null
    stopVerbs()
    if (done) $('#deepwiki-source').show()
    $('#deepwiki-ask').show()
  }

  function ask () {
    const cached = readCache()
    if (cached && cached.html) {
      finish(cached.html, cached.source_url)
      return
    }

    $.ajax({
      url: MCP_URL,
      method: 'POST',
      contentType: 'application/json',
      headers: { Accept: 'application/json, text/event-stream' },
      dataType: 'text',
      data: JSON.stringify({
        jsonrpc: '2.0',
        id: 1,
        method: 'tools/call',
        params: {
          name: 'ask_question',
          arguments: {
            repoName: REPO,
            question: question + '\n\n' + USER_FOCUS
          }
        }
      })
    }).then(function (body) {
      if (failed) return
      const text = mcpText(parseSse(body))
      if (!text.trim()) throw new Error('empty')
      const href = extractSourceUrl(text)
      const html = answerHtml(cleanMarkdown(text))
      if (!html) throw new Error('empty html')
      writeCache({ html: html, source_url: href })
      finish(html, href)
    }).catch(fail)
  }

  tickTimer = window.setInterval(step, TICK_MS)
  timeoutTimer = window.setTimeout(fail, TIMEOUT_MS)
  startVerbs()
  ask()
})()
