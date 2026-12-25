import js from '@eslint/js'
import globals from 'globals'
import bootstrap4Leftovers from './config/bootstrap4_leftovers.json' with { type: 'json' }

// Our files and templates' inline scripts are classic scripts sharing the page's global scope: libraries come from the CDN
// (config/frontend_dependencies.rb and layouts/_dependencies.erb, or a page's own <script src>), and some files and
// templates define functions others call
const libraries = [
  'bootstrap', 'Chart', 'ChartDataLabels', 'ClassicEditor', 'Coloris', 'cytoscape', 'DataTable', 'flatpickr',
  'FullCalendar', 'google', 'grecaptcha', 'iframely', 'introJs', 'jsQR', 'markerClusterer', 'Stripe'
]
const shared = [
  'calendarOptions', 'countUp', 'cssColor', 'DandelionMap', 'destroyLinkFor', 'drawSpanTreeGuides', 'fixedHeaderHeight', 'hideTooltips', 'initQuestionsPreview',
  'onContentLoaded', 'placeAutocomplete', 'renderSearchAutocompleteItem', 'scrollMessageThreadToBottom', 'scrollspy', 't'
]
// Selects string literals and the static parts of template literals whose text matches a regex (esquery's /.../ syntax),
// anywhere or as arguments of the calls a parent selector matches
const strings = (regex, parent) => {
  const [literal, template] = [`Literal[value=${regex}]`, `TemplateLiteral > TemplateElement[value.cooked=${regex}]`]
  return parent ? `${parent} > ${literal}, ${parent} > ${template}` : `${literal}, ${template}`
}

// Text people read, handed to the page as a literal: a run of two letters in a row between tags (or the string's ends),
// with no = " or / in it (so not a piece of a tag's attributes, a URL or a path), in a string given to what puts text
// or HTML on the page, asks the viewer something or sets an attribute they read: on its own, or joined, chosen or
// interpolated (TemplateElements), but not a call's argument there, like a t('key') call's key. append and its kin also
// take FormData's and URLSearchParams' names, so only HTML with text in it counts there
const readable = '/(^|>)[^<>="/]*[A-Za-z]{2}[^<>="/]*(<|$)/'
const readableHtml = '/>[^<>="/]*[A-Za-z]{2}[^<>="/]*(<|$)|^[^<>="/]*[A-Za-z]{2}[^<>="/]*</'
const literals = (regex, parent) => [
  strings(regex, parent),
  ...['BinaryExpression', 'ConditionalExpression', 'LogicalExpression'].map((expression) =>
    `${parent} > ${expression} Literal[value=${regex}]:not(CallExpression > Literal), ${parent} > ${expression} TemplateElement[value.cooked=${regex}]`)
]
const untranslated = [
  ...literals(readable, 'CallExpression[callee.property.name=/^(text|html|replaceWith)$/]'),
  ...literals(readableHtml, 'CallExpression[callee.property.name=/^(append|prepend|before|after)$/]'),
  ...literals(readable, 'CallExpression[callee.name=/^(alert|confirm|prompt)$/]'),
  ...literals(readable, 'AssignmentExpression[left.property.name=/^(textContent|innerText|innerHTML|outerHTML|title|placeholder)$/]'),
  // The value .attr('title', 'x') sets, not the attribute's name
  ...['Literal', 'TemplateLiteral', 'BinaryExpression', 'ConditionalExpression', 'LogicalExpression'].map((value) =>
    `CallExpression[callee.property.name='attr'][arguments.0.value=/^(title|placeholder|alt|aria-label|data-bs-title)$/] > ${value}.arguments:nth-child(2)`)
    .flatMap((attrValue) => [`${attrValue}[value=${readable}]`, `${attrValue} Literal[value=${readable}]:not(CallExpression > Literal)`, `${attrValue} TemplateElement[value.cooked=${readable}]`])
].join(', ')

// Bootstrap 4 classes and attributes that Bootstrap 5 renamed or dropped, shared with DesignClasses
const classCalls = 'CallExpression[callee.property.name=/^(addClass|removeClass|toggleClass)$/]'
const bootstrap4 = [
  ...bootstrap4Leftovers.classes.map(({ pattern, use }) => ({
    // In a class attribute, or added, removed or toggled as a class
    selector: [
      strings(`/class=["'][^"']*(?<![\\w-])(?:${pattern})(?![\\w-])/`),
      strings(`/(^|\\s)(?:${pattern})(\\s|$)/`, classCalls),
      strings(`/^(?:${pattern})$/`, "CallExpression[callee.object.property.name='classList']")
    ].join(', '),
    message: `Bootstrap 4 class: in Bootstrap 5, use ${use}.`
  })),
  ...bootstrap4Leftovers.attributes.map(({ pattern, use }) => ({
    selector: strings(`/(?<![\\w-])(?:${pattern})(?![\\w-])/`),
    message: `Bootstrap 4 attribute: in Bootstrap 5, use ${use}.`
  }))
]

// Templates' JavaScript, linted as one script per template: everything else is blanked, so lines and columns stay put.
// Inline <script>s (not src or other types, like JSON) keep their place; event attributes (onclick="...") become
// ;()=>{...}; over their name, quotes and the character after, so each is a function, as in the browser. ERB output becomes __erb, and other ERB
// tags spaces. An attribute's HTML entities (&quot;) are decoded, with the spaces they free at the end of their line, and
// shifts records where, so templateMessages can put columns back
const SCRIPT = /<script\b((?:<%[\s\S]*?%>|[^>])*)>([\s\S]*?)<\/script>/gi
const HANDLER = /(\son[a-z]{2,}\s*=\s*)(["'])((?:<%[\s\S]*?%>|(?!\2)[\s\S])*)\2/gi
const ENTITY = /&(?:[a-z]+|#\d+|#x[\da-f]+);/gi
const ENTITIES = { quot: '"', apos: "'", amp: '&', lt: '<', gt: '>', nbsp: '\u00a0' }
const blank = (text) => text.replace(/[^\n]/g, ' ')
const erbToJs = (text) => text.replace(/<%(==?|#|-)?[\s\S]*?%>/g, (tag, kind) => kind === '=' || kind === '==' ? `__erb${blank(tag.slice(5))}` : blank(tag))
function decode (entity) {
  const name = entity.slice(1, -1).toLowerCase()
  if (name.startsWith('#x')) return String.fromCodePoint(parseInt(name.slice(2), 16))
  if (name.startsWith('#')) return String.fromCodePoint(parseInt(name.slice(1), 10))
  return ENTITIES[name] ?? entity
}
function templateJs (template) {
  const out = blank(template).split('')
  const put = (at, text) => out.splice(at, text.length, ...text)
  const lineStarts = [0, ...[...template.matchAll(/\n/g)].map((newline) => newline.index + 1)]
  const lineOf = (at) => lineStarts.findLastIndex((start) => start <= at)
  const shifts = {} // line => [[from, to, shift]]: 0-based columns, between an entity and the spaces it freed
  const scripts = []
  for (const match of template.matchAll(SCRIPT)) {
    scripts.push([match.index, match.index + match[0].length])
    const attributes = match[1].replace(/<%[\s\S]*?%>/g, '')
    if (/\bsrc\s*=/i.test(attributes) || /\btype\s*=\s*["']?(?!text\/javascript|module)/i.test(attributes)) continue
    put(match.index + match[0].length - '</script>'.length - match[2].length, erbToJs(match[2]))
  }
  for (const match of template.matchAll(HANDLER)) {
    if (scripts.some(([start, end]) => match.index >= start && match.index < end)) continue
    const quote = match.index + match[1].length
    let at = quote + 1
    const code = erbToJs(match[3]).split('\n').map((line, index, lines) => {
      const line0 = lineOf(at)
      const column = at - lineStarts[line0]
      const found = []
      let freed = 0
      const decoded = line.replace(ENTITY, (entity, offset) => {
        const text = decode(entity)
        freed += entity.length - text.length
        found.push([column + offset + entity.length - freed, entity.length - text.length])
        return text
      }) + (index === lines.length - 1 ? '};' : '')
      for (const [from, shift] of found) (shifts[line0] ||= []).push([from, column + decoded.length, shift])
      at += line.length + 1
      return decoded + ' '.repeat(freed)
    }).join('\n')
    put(quote - 5, `;()=>{${code}`)
  }
  return { text: out.join(''), shifts }
}

// Puts back the columns an attribute's decoded entities moved
function templateMessages (messages, shifts, lines) {
  const original = (line, column) => column && column + (shifts[line - 1] || []).reduce((sum, [from, to, shift]) => column - 1 >= from && column - 1 < to ? sum + shift : sum, 0)
  return messages
    .map((message) => ({ ...message, column: original(message.line, message.column), endColumn: original(message.endLine, message.endColumn) }))
    // Not the semicolons templateJs put round an event attribute, only those in the template
    .filter((message) => message.ruleId !== 'semi' || lines[message.line - 1][message.column - 1] === ';')
}
const templates = new Map() // filename => what templateMessages needs of the template being linted

const javascript = {
  ecmaVersion: 'latest',
  sourceType: 'script',
  globals: {
    ...globals.browser,
    ...globals.jquery,
    ...Object.fromEntries([...libraries, ...shared].map((name) => [name, 'readonly']))
  }
}

const untranslatedText = {
  selector: untranslated,
  message: "Text people read comes from app/locale (AGENTS.md, Translation): t('key') for js.key in app/locale/js.yml, or <%== t('...').to_json %> in a template."
}

// jQuery's deprecated shorthands for .on(event, ...)
const jqueryEvents = 'blur|change|click|contextmenu|dblclick|focus|focusin|focusout|keydown|keypress|keyup|mousedown|mouseenter|mouseleave|mousemove|mouseout|mouseover|mouseup|submit'

const rules = {
  // Top-level functions are shared with other scripts and inline <script>s, so only flag unused locals
  'no-unused-vars': ['error', { vars: 'local' }],
  // Files that define the shared functions above declare them, which is not a redeclaration
  'no-redeclare': ['error', { builtinGlobals: false }],
  'no-empty': ['error', { allowEmptyCatch: true }],
  // let and const are block-scoped and can't be read before they're declared. A top-level var in a classic script is a
  // window global that other files and templates may read (shared above): keep one of those with a disable saying so
  'no-var': 'error',
  'prefer-const': 'error',
  // == converts types ('' == 0); smart still allows == null, which matches null and undefined
  eqeqeq: ['error', 'smart'],
  // A closure made in a loop over var sees the loop's last value
  'no-loop-func': 'error',
  // Requests use jQuery, not fetch (templates get the same check from .erb_linters/jquery_requests.rb). Where an API needs a
  // real Promise (ClipboardItem), wrap the request: Promise.resolve($.get(url))
  'no-restricted-globals': ['error', { name: 'fetch', message: 'Use jQuery ($.get, $.getJSON, $.post, $.ajax) for requests, not fetch.' }],
  // Statements end without a semicolon, but where the next line's start needs one
  semi: ['error', 'never'],
  // Rules from the Design section of AGENTS.md (templates get the same checks from .erb_linters/design_classes.rb)
  'no-restricted-syntax': ['error',
    {
      // Given a handler: .click() with none triggers the event, and an API of another library's can share a name
      selector: `CallExpression[callee.property.name=/^(${jqueryEvents})$/][arguments.0.type=/^((Arrow)?FunctionExpression|Identifier)$/], CallExpression[callee.property.name=/^(hover|select|scroll|resize)$/][arguments.0.type=/^(Arrow)?FunctionExpression$/]`,
      message: "Bind events with .on('click', ...), not jQuery's deprecated .click(...), .change(...) and the like."
    },
    {
      selector: [
        strings('/(^|\\s)d-none(\\s|$)/', classCalls),
        strings('/^d-none$/', "CallExpression[callee.object.property.name='classList']")
      ].join(', '),
      message: 'To show and hide elements, start them hidden with style="display: none" and use .show() / .hide() / .toggle(), not d-none (Bootstrap\'s d-* classes are !important).'
    },
    {
      selector: strings('/(^|[^\\w-])[a-z][a-z-]*-success([^\\w-]|$)/'),
      message: 'Success is the theme colour, so use -primary, not -success.'
    },
    {
      selector: strings('/(^|[^\\w-])badge-(primary|secondary|success|danger|warning|info|light|dark)([^\\w-]|$)/'),
      message: 'Badges are badge text-bg-*; there is no badge-* colour class.'
    },
    {
      // In a class attribute, or added as a class
      selector: [
        strings('/class=["\'][^"\']*(?<![\\w-])label(?![\\w-])/'),
        strings('/(^|\\s)label(\\s|$)/', 'CallExpression[callee.property.name=/^(addClass|toggleClass)$/]')
      ].join(', '),
      message: 'There is no .label class; use badge text-bg-*.'
    },
    {
      // In a class attribute, or added as a class
      selector: [
        strings('/class=["\'][^"\']*(?<![\\w-])text-(muted|secondary)(?![\\w-])/'),
        strings('/(^|\\s)text-(muted|secondary)(\\s|$)/', classCalls)
      ].join(', '),
      message: 'Secondary text is text-body-secondary.'
    },
    {
      selector: strings('/<select(?![^>]*(?<![\\w-])form-select(?![\\w-]))[^>]*>/'),
      message: 'Selects take form-select.'
    },
    ...bootstrap4,
    untranslatedText
  ]
}

export default [
  {
    ignores: ['.claude/**', 'vendor/**', 'app/assets/javascripts/ext/**', 'ckeditor/**', 'node_modules/**']
  },
  js.configs.recommended,
  {
    files: ['app/assets/javascripts/**/*.js'],
    languageOptions: javascript,
    // Split a file by what its parts do before it's this long. Templates have a limit of their own, scripts included
    // (FILE_LIMITS in test/lint_test.rb)
    rules: { ...rules, 'max-lines': ['error', { max: 450, skipBlankLines: true, skipComments: true }] }
  },
  {
    files: ['app/views/**/*.erb'],
    plugins: {
      erb: {
        processors: {
          scripts: {
            preprocess (template, filename) {
              const { text, shifts } = templateJs(template)
              templates.set(filename, { shifts, lines: template.split('\n') })
              return [{ text, filename: 'scripts.js' }]
            },
            postprocess ([messages], filename) {
              const { shifts, lines } = templates.get(filename)
              templates.delete(filename)
              return templateMessages(messages, shifts, lines)
            }
          }
        }
      }
    },
    processor: 'erb/scripts'
  },
  {
    files: ['app/views/**/*.erb/*.js'],
    languageOptions: { ...javascript, globals: { ...javascript.globals, __erb: 'readonly' } },
    rules
  },
  {
    // Only staff see these, so they stay in English (AGENTS.md, Translation), as erb_lint's UntranslatedText leaves them
    files: ['app/views/dadmin/**/*.erb/*.js', 'app/views/design.erb/*.js'],
    rules: { 'no-restricted-syntax': rules['no-restricted-syntax'].filter((rule) => rule !== untranslatedText) }
  }
]
