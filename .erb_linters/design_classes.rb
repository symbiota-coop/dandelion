# frozen_string_literal: true

require 'json'

module ERBLint
  module Linters
    # Rules from the Design section of AGENTS.md that a template's classes, and the JavaScript in its Ruby (onclick: '...'),
    # can break. ESLint checks the template's own scripts and event attributes (eslint.config.mjs)
    class DesignClasses < Linter
      include LinterRegistry

      BOOTSTRAP_COLOURS = 'primary|secondary|success|danger|warning|info|light|dark'

      PATTERNS = {
        # Success is the theme colour
        /(?<![\w-])[a-z][a-z-]*-success(?![\w-])/ => 'Success is the theme colour, so use `-primary`, not `-success`.',
        # Bootstrap 5 dropped the badge colour classes
        /(?<![\w-])badge-(?:#{BOOTSTRAP_COLOURS})(?![\w-])/o => 'Badges are `badge text-bg-*`; there is no `badge-*` colour class.'
      }.freeze

      # Bootstrap's d-* classes are !important, so .show() can't undo them
      D_NONE_CALLS = /\b(?:(?:add|remove|toggle)Class|classList\.(?:add|remove|toggle))\(\s*(['"])d-none\1/
      D_NONE = 'To show and hide elements from JS, start them hidden with `style="display: none"` and use `.show()` / `.hide()` / `.toggle()`, not `d-none`.'
      # ERB tags, whose Ruby can hold JavaScript
      ERB_TAGS = /<%(?!#).*?%>/m

      # class="..." attributes and class: '...' options in Ruby
      CLASS_LISTS = /\bclass(?:=|:\s*)(['"])(.*?)\1/m
      # <select> tags and select_tag calls, which take form-select, even ones Select2 replaces, so they look right until it
      # loads (the form builder's select_block adds it)
      SELECTS = /<select\b(?:[^>"']|"[^"]*"|'[^']*')*>|\bselect_tag\b.*?%>/m
      FORM_SELECT = /(?<![\w-])form-select(?![\w-])/
      # Classes added from JavaScript
      CLASS_CALLS = /\b(?:(?:add|remove|toggle)Class|classList\.(?:add|remove|toggle))\(\s*(['"])(.*?)\1/

      # Bootstrap 4 classes and attributes that Bootstrap 5 renamed or dropped, with what replaces each, shared with ESLint:
      # add one there if you find another
      BOOTSTRAP_4 = JSON.parse(File.read(File.expand_path('../config/bootstrap4_leftovers.json', __dir__), encoding: 'UTF-8'))
      BOOTSTRAP_4_CLASSES = BOOTSTRAP_4['classes'].to_h do |entry|
        [/(?<![\w-])(?:#{entry['pattern']})(?![\w-])/, "Bootstrap 4 class: in Bootstrap 5, use #{entry['use']}."]
      end.freeze
      # As attributes (data-toggle="...") and as data: { toggle: ... } in Ruby
      BOOTSTRAP_4_ATTRIBUTES = BOOTSTRAP_4['attributes'].flat_map do |entry|
        message = "Bootstrap 4 attribute: in Bootstrap 5, use #{entry['use']}."
        [
          [/(?<![\w-])(?:#{entry['pattern']})(?![\w-])/, message],
          [/\bdata:\s*\{[^}]*?(?<![\w-])\K(?:#{entry['pattern'].delete_prefix('data-')}):/, message]
        ]
      end.freeze

      # .show on a .btn is Bootstrap's open-dropdown state, styled like .active, so an outline button with it looks solid
      # (options.erb and teams.erb hooked their scripts on it)
      BUTTON = /(?<![\w-])btn(?![\w-])/
      SHOW = /(?<![\w-])show(?![\w-])/
      BUTTON_SHOW = '`.show` on a `.btn` is Bootstrap\'s open-dropdown state, which fills it in like `.active`: hook scripts on a class of our own (`form-toggle`).'

      # A card's header is a plain .card-header, but for booking and paying, which are green, in these templates
      CARD_HEADER = /(?<![\w-])card-header(?![\w-])/
      CARD_HEADER_PRIMARY = /(?<![\w-])(?:text-)?bg-primary(?![\w-])/
      BOOKING_TEMPLATES = %r{app/views/(?:purchase/\w+|events/(?:event|_sidebar|_success|_waitlist)|gatherings/_owed|design)\.erb\z}
      CARD_HEADER_GREEN = 'Card headers are a plain `card-header`; `text-bg-primary` is only for booking and paying. If this is, add the template to `BOOKING_TEMPLATES`.'

      # Secondary text is .text-body-secondary: .text-muted is deprecated, and .text-secondary another grey
      GREY_TEXT = /(?<![\w-])text-(?:muted|secondary)(?![\w-])/
      GREY_TEXT_USE = 'Secondary text is `text-body-secondary`.'
      # h5 is the smallest heading we use, a step above body text; h6 is left to user-written descriptions
      H6 = /<h6\b/
      H6_CLASS = /(?<![\w-])h6(?![\w-])/
      H6_USE = 'The smallest heading is h5 (`.h5`); h6 is only for what users write.'
      # A badge with no colour class has no background, so its white text can't be seen. One with Ruby in its classes, or a
      # background of its own (a hashed colour), has one, and badge-* classes have a message of their own
      BADGE = /(?<![\w-])badge(?![\w-])/
      BADGE_COLOUR = /(?<![\w-])(?:text-bg-|text-primary(?![\w-])|badge-(?:payment-|#{BOOTSTRAP_COLOURS}))|<%/o
      BADGE_USE = 'A badge needs a colour: `badge text-bg-*`, by what it means (the design guide\'s Badges).'
      # Buttons side by side go in a flex row with a gap, so they line up and keep it when they wrap
      BUTTON_MARGIN = /(?<![\w-])ms-[1-5](?![\w-])/
      BUTTON_MARGIN_USE = 'Put buttons side by side in `d-flex flex-wrap gap-2`, rather than `ms-*` on the second.'
      # Tabs scroll sideways in a .nav-wrapper rather than wrap (tabs.js)
      TABS = /<ul\b[^>]*\bclass="[^"]*(?<![\w-])nav-tabs(?![\w-])/
      TABS_WRAPPED = /<div\b[^>]*\bclass="[^"]*(?<![\w-])nav-wrapper(?![\w-])[^"]*"[^>]*>(?:\s|<%#(?:[^%]|%(?!>))*%>)*\z/
      TABS_USE = 'Tabs go straight inside a `.nav-wrapper`, which scrolls them sideways on phones.'

      def run(processed_source)
        source = processed_source.file_content

        (PATTERNS.to_a + BOOTSTRAP_4_ATTRIBUTES).each do |pattern, message|
          source.scan(pattern) { add(processed_source, Regexp.last_match.begin(0)...Regexp.last_match.end(0), message) }
        end

        source.scan(CLASS_LISTS) do
          match = Regexp.last_match
          classes = match[2].gsub(/<%.*?%>/m) { |erb| ' ' * erb.length } # Ruby inside the attribute isn't a class
          check_classes(processed_source, classes, match.begin(2), label: true)
          check_button_show(processed_source, classes, match.begin(2))
          check_card_header(processed_source, classes, match.begin(2))
          check_badge(processed_source, match, source)
        end

        source.scan(H6) { add(processed_source, Regexp.last_match.begin(0)...Regexp.last_match.end(0), H6_USE) }
        source.scan(TABS) do
          match = Regexp.last_match
          add(processed_source, match.begin(0)...match.end(0), TABS_USE) unless match.pre_match.match?(TABS_WRAPPED)
        end

        source.scan(SELECTS) do
          match = Regexp.last_match
          next if match[0].match?(FORM_SELECT)

          add(processed_source, match.begin(0)...(match.begin(0) + match[0][/\A\S+/].length), 'Selects take `form-select`.')
        end

        source.scan(ERB_TAGS) do
          tag = Regexp.last_match
          tag[0].scan(D_NONE_CALLS) { add(processed_source, (tag.begin(0) + Regexp.last_match.begin(0))...(tag.begin(0) + Regexp.last_match.end(0)), D_NONE) }
          tag[0].scan(CLASS_CALLS) do
            match = Regexp.last_match
            check_classes(processed_source, match[2], tag.begin(0) + match.begin(2))
          end
        end
      end

      private

      # Checks a list of class names that starts at offset in the source
      def check_classes(processed_source, classes, offset, label: false)
        checks = BOOTSTRAP_4_CLASSES.to_a
        checks << [GREY_TEXT, GREY_TEXT_USE] << [H6_CLASS, H6_USE]
        checks << [/(?<![\w-])label(?![\w-])/, 'There is no `.label` class; use `badge text-bg-*`.'] if label
        checks << [BUTTON_MARGIN, BUTTON_MARGIN_USE] if label && classes.match?(BUTTON)
        checks.each do |pattern, message|
          classes.to_enum(:scan, pattern).each do
            range = (offset + Regexp.last_match.begin(0))...(offset + Regexp.last_match.end(0))
            add(processed_source, range, message)
          end
        end
      end

      def check_button_show(processed_source, classes, offset)
        return unless classes.match?(BUTTON) && (match = classes.match(SHOW))

        add(processed_source, (offset + match.begin(0))...(offset + match.end(0)), BUTTON_SHOW)
      end

      # Given the match of its class list, with its Ruby
      def check_badge(processed_source, match, source)
        return unless (badge = match[2].match(BADGE)) && !match[2].match?(BADGE_COLOUR)

        tag = source[(source.rindex('<', match.begin(0)) || 0)...(source.index(/(?<!%)>/, match.end(0)) || source.length)]
        return if tag.match?(/\bbackground(?:-color)?:/)

        add(processed_source, (match.begin(2) + badge.begin(0))...(match.begin(2) + badge.end(0)), BADGE_USE)
      end

      def check_card_header(processed_source, classes, offset)
        return unless classes.match?(CARD_HEADER) && (green = classes.match(CARD_HEADER_PRIMARY))
        return if processed_source.filename.match?(BOOKING_TEMPLATES)

        add(processed_source, (offset + green.begin(0))...(offset + green.end(0)), CARD_HEADER_GREEN)
      end

      def add(processed_source, range, message)
        add_offense(processed_source.to_source_range(range), "DesignClasses: #{message}")
      end
    end
  end
end
