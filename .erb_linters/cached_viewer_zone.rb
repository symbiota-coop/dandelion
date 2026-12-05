# frozen_string_literal: true

module ERBLint
  module Linters
    # cp caches a partial's HTML for every viewer, so a partial it caches (or one those render) can't show times in the
    # viewer's zone: the first viewer's would be shown to everyone. Event cards did, keying their fragments by zone
    # instead, and their badge's date (`event.start_time.to_date`, which Mongoid gives in `Time.zone`) came out in whichever
    # zone loaded it first. Show them with local_time_tag (date_helpers.rb), which the browser rewrites in the viewer's.
    # A cp call whose line names the zone (its key has it, as events/trending's does) isn't checked
    class CachedViewerZone < Linter
      include LinterRegistry

      MESSAGE = 'CachedViewerZone: `cp` caches this partial for every viewer, so `%<code>s` would show everyone the zone ' \
                'of whoever loaded it first: use `local_time_tag(event, format)` (date_helpers.rb), which the browser ' \
                'rewrites in the viewer\'s zone.'

      ROOT = File.expand_path('..', __dir__)
      # The when_details helpers (not the model's, given a zone), Time.zone, the viewer's zone itself, and time fields,
      # which Mongoid gives in Time.zone, turned into dates or text
      VIEWER_ZONE = /
        (?<![.\w])(?:concise_)?when_details\(
        | \bTime\.zone\b
        | \bcurrent_account\.time_zone\b
        | \bsession\[:time_zone\]
        | \b(?:start|end)_time\.(?:to_date|to_fs|to_s|strftime|hour|day|wday|month|year)\b
      /x
      CP_CALL = /\bcp[ (]\s*:['"]([^'"]+)['"](.*)/
      PARTIAL_CALL = /\bpartial[ (]\s*:?['"]([^'"]+)['"]/
      CODE = /<%(?![#%])=?(.*?)-?%>/m

      # The template files of the partials cp caches, and those they render
      def self.cached_partials
        @cached_partials ||= begin
          queue = Dir[File.join(ROOT, 'app/{views,helpers,controllers}/**/*.{erb,rb}')].flat_map do |file|
            File.read(file, encoding: Encoding::UTF_8).scan(CP_CALL).reject { |_, rest| rest.match?(/time_?zone/) }.map { |slug, _| partial_file(slug) }
          end
          found = Set.new
          while (file = queue.shift)
            next if found.include?(file) || !File.exist?(file)

            found << file
            queue.concat(File.read(file, encoding: Encoding::UTF_8).scan(PARTIAL_CALL).map { |(slug)| partial_file(slug) })
          end
          found
        end
      end

      def self.partial_file(slug)
        File.join(ROOT, 'app/views', File.dirname(slug), "_#{File.basename(slug)}.erb")
      end

      def run(processed_source)
        return unless self.class.cached_partials.include?(File.expand_path(processed_source.filename))

        processed_source.file_content.scan(CODE) do
          code_start = Regexp.last_match.begin(1)
          Regexp.last_match[1].to_enum(:scan, VIEWER_ZONE).each do
            match = Regexp.last_match
            range = (code_start + match.begin(0))...(code_start + match.end(0))
            add_offense(processed_source.to_source_range(range), format(MESSAGE, code: match[0].chomp('(')))
          end
        end
      end
    end
  end
end
