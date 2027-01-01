# frozen_string_literal: true

module ERBLint
  module Linters
    # A search form of MIN_FIELDS fields or more goes in a search well (<div class="search border rounded ...">), its labels
    # above its fields, which lines up when it wraps, where a .form-inline of that many runs onto a ragged second line (the
    # organisation orders page did this). Search forms are those sent with GET, or with .searchForm. Checkboxes aren't
    # counted, as they're small and have no label above them, nor are fields a partial adds, and one in a loop counts once.
    # A form whose well is in another template says so in a disable comment
    class SearchWell < Linter
      include LinterRegistry

      MIN_FIELDS = 4
      MESSAGE = "SearchWell: A search form with #{MIN_FIELDS} fields or more (not counting checkboxes) goes in a search well: " \
                '`<div class="search border rounded p-3 pb-lg-0 mb-3">` around it, and its fields in a `row gx-2 align-items-end` ' \
                "(organisations/orders.erb, and the design guide's Filter forms).".freeze

      FORM = /<%=?\s*form_tag\b.*?%>|<form\b(?:[^>"']|"[^"]*"|'[^']*')*>/m
      SEARCH_FORM = /\bmethod(?:=|:\s*):?["']?get\b|(?<![\w-])searchForm(?![\w-])/i
      FIELD = /\b(?:\w+_field|select|text_area)_tag\b|<(?:select|textarea|input)\b(?:[^>"']|"[^"]*"|'[^']*')*>/
      NOT_A_FIELD = /\Ahidden_field_tag|\btype=["']?(?:hidden|submit|button|checkbox|radio)\b/
      WELL = /<div\b[^>]*\bclass="(?:[^"]*\s)?search(?:\s[^"]*)?"/

      ERB_COMMENT = /<%#(?:[^%]|%(?!>))*%>/
      ERB_TAG = /<%(?![#%])=?(.*?)-?%>/m
      # Ruby that opens a block a later <% end %> closes
      OPENS = /\A\s*(?:if|unless|case|while|until|for|begin)\b|\bdo\s*(?:\|[^|]*\|)?\s*\z/
      CLOSES = /\A\s*end\b/

      def run(processed_source)
        # Comments are blanked rather than taken out, so offsets still match
        source = processed_source.file_content.gsub(ERB_COMMENT) { |comment| ' ' * comment.length }

        source.scan(FORM) do
          form = Regexp.last_match
          next unless form[0].match?(SEARCH_FORM)
          next if field_count(form_body(form)) < MIN_FIELDS || in_well?(form.pre_match)

          add_offense(processed_source.to_source_range(form.begin(0)...(form.begin(0) + form[0][/\A.*/].length)), MESSAGE)
        end
      end

      private

      # What's between the form's opening tag and its end: </form>, or the <% end %> of form_tag's block
      def form_body(form)
        rest = form.post_match
        return rest[0...(rest.index('</form>') || rest.length)] if form[0].start_with?('<form')

        depth = 1
        rest.scan(ERB_TAG) do |(ruby)|
          depth += 1 if ruby.match?(OPENS)
          depth -= 1 if ruby.match?(CLOSES)
          return rest[0...Regexp.last_match.begin(0)] if depth.zero?
        end
        rest
      end

      def field_count(body)
        body.scan(FIELD).count { |field| !field.match?(NOT_A_FIELD) }
      end

      # Whether a well opened before the form is still open at it
      def in_well?(before)
        return false unless (start = before.rindex(WELL))

        inside = before[start..]
        inside.scan(/<div\b/).size > inside.scan('</div>').size
      end
    end
  end
end
