# Fields whose errors are recorded against other attributes (see form_or_tag_field)
FORM_FIELD_ERROR_ATTRIBUTES = { price_or_range: %i[price range_min range_max] }.freeze

Dandelion::App.helpers do
  def wrap_doc_tables(doc)
    doc.css('table').each do |table|
      table['class'] = ['table', 'table-bordered', table['class']].compact.join(' ')
      wrapper = Nokogiri::XML::Node.new('div', table.document)
      wrapper['class'] = 'doc-table-wrap'
      table.add_previous_sibling(wrapper)
      wrapper.add_child(table)
    end
  end

  def md(text, **)
    MarkdownRenderer.render(text, **)
  end

  def docs_html(html, slug:, name:)
    doc = Nokogiri::HTML.fragment(html)
    headings = []
    current = nil

    doc.css('h2, h3').each do |el|
      el['id'] = el.text.parameterize
      if el.name == 'h2'
        current = { id: el['id'], text: el.text.strip, h3s: [] }
        headings << current
      elsif current
        current[:h3s] << { id: el['id'], text: el.text.strip }
      end
    end

    doc.css('.raw-html-embed').each do |embed|
      quotes = []
      node = embed.next_element
      while node && node.name == 'blockquote'
        quotes << node
        node = node.next_element
      end
      next if quotes.empty?

      details = Nokogiri::XML::Node.new('details', embed.document)
      details['class'] = 'doc-transcript'
      summary = Nokogiri::XML::Node.new('summary', embed.document)
      summary.content = t('helpers.markup_helpers.show_transcript')
      details.add_child(summary)
      quotes.first.add_previous_sibling(details)
      quotes.each { |quote| details.add_child(quote) }
    end

    wrap_doc_tables(doc)

    following_text = lambda do |el|
      parts = []
      node = el
      while node && !(node.element? && %w[h2 h3].include?(node.name))
        parts << node.text if node.element?
        node = node.next_sibling
      end
      parts.join(' ').gsub(/\s+/, ' ').strip
    end

    sections = [{ heading: name, headingId: slug, text: following_text.call(doc.children.first) }]
    doc.css('h2, h3').each do |el|
      sections << { heading: el.text.strip, headingId: el['id'], text: following_text.call(el.next_sibling) }
    end

    { html: doc.to_html, headings: headings, sections: sections }
  end

  # Messages are plain text (the messages box is a textarea), so they're escaped rather than sanitised as HTML: what
  # someone types shows as typed, < and all, and no markup, however deeply nested, reaches the HTML parser. Then line
  # breaks, and links for URLs and email addresses (Rinku, with no target, onto http(s) and mailto only)
  def message_html(message)
    plain_text_html(message.body)
  end

  # Rich text people wrote (CKEditor HTML: descriptions, intros, questions and answers, thank-you texts), sanitized with
  # Sanitize::Config::DANDELION, so it keeps its formatting but no scripts, event handlers or javascript: links. links:
  # true first links bare URLs and email addresses (Rinku), for text that may have been typed plain; iframes: true keeps
  # http(s) iframes too (Sanitize::Config::IFRAMES), for event descriptions. Templates show rich text with this rather
  # than calling Sanitize themselves (Dandelion/RichText). Emails use EmailHelper.rich_text, which makes the HTML
  # email-friendly and stops it using Mailgun's %recipient% variables
  def rich_text(html, links: false, iframes: false)
    html = html.to_s
    html = Rinku.auto_link(html) if links
    Sanitize.fragment(html, iframes ? Sanitize::Config::IFRAMES : Sanitize::Config::DANDELION).html_safe
  end

  # The text of some HTML with every tag taken out, still escaped, for names and the like that may hold markup: unlike
  # rich_text, no formatting is kept
  def strip_html(html)
    Sanitize.fragment(html.to_s).html_safe
  end

  # Plain text someone typed into a textarea, like a message or how to book a private session: escaped, with line
  # breaks, and links for URLs and email addresses. links: false leaves them as text (a vouch's testimonial, where
  # links would invite spam)
  def plain_text_html(text, links: true)
    html = ERB::Util.html_escape(text.to_s)
    html = Rinku.auto_link(html, :all, nil, nil, Rinku::AUTOLINK_SHORT_DOMAINS) if links
    html.gsub("\n", '<br>').html_safe
  end

  def timeago(time)
    %(<relative-time datetime="#{time.iso8601}" tense="past" threshold="P100Y">#{time}</relative-time>).html_safe
  end

  def money_symbol(currency)
    Money.new(0, currency).symbol
  rescue Money::Currency::UnknownCurrency
    currency
  end

  def m(amount, currency)
    if amount.is_a?(Money)
      amount.exchange_to(currency).format(no_cents_if_whole: true)
    else
      Money.new(amount * 100, currency).format(no_cents_if_whole: true)
    end
  rescue Money::Bank::UnknownRate, Money::Currency::UnknownCurrency
    "#{currency} #{amount}"
  end

  def compact_amount_for_input(amount)
    return '' if amount.nil?

    x = amount.to_f.round(2)
    format('%.2f', x).sub(/\.?0+$/, '').sub(/\.$/, '')
  end

  def u(url)
    URI::Parser.new.escape(url) if url
  end

  def form_or_tag_field(form, type, field_name, **options)
    if defined?(form) && form
      # For check_box, strip value/checked options as form builder handles these via model
      options = options.except(:value, :checked) if type == :check_box
      # Mark fields with errors the Bootstrap 5 way
      error_attributes = FORM_FIELD_ERROR_ATTRIBUTES.fetch(field_name, [field_name])
      options[:class] = "#{options[:class]} is-invalid".strip if error_attributes.any? { |attribute| form.object.errors[attribute].any? }
      form.send(type, field_name, **options)
    else
      send("#{type}_tag", nil, **options, 'data-field': field_name.to_s)
    end
  end

  def checkbox(name, slug: nil, checked: false, form_group_class: nil, disabled: false)
    slug ||= name.force_encoding('utf-8').parameterize.underscore
    checked_or_param = checked || params[:"#{slug}"]
    %(<div class="form-group #{form_group_class}">
       <div class="form-check form-check-inline">
          #{check_box_tag :"#{slug}", checked: checked_or_param, id: "#{slug}_checkbox", class: 'form-check-input', disabled: disabled}
          <label class="form-check-label" for="#{slug}_checkbox">#{name}</label>
        </div>
    </div>).html_safe
  end

  def quick_colors(count: 13, saturation_start: 80, saturation_end: 95, lightness: 50, primary: DEFAULT_THEME_COLOR)
    step = 360.0 / count
    base_hue = ColorMath.hsl(primary)[0].round
    colors = (0...count).map do |i|
      next primary if i == 0

      saturation = saturation_start + ((saturation_end - saturation_start) * i.to_f / (count - 1))
      ColorMath.hsl_to_hex((base_hue + (i * step)) % 360, saturation.round / 100.0, lightness / 100.0)
    end
    colors.reject.with_index { |_, i| i == 1 }[0..-4]
  end

  # The declarations in theme.css's :root block for a theme colour: its --theme-500 and the rgb triplet Bootstrap's
  # rgba(var(--bs-*-rgb)) colours need, with the accents that follow them. app.css derives the ramp
  def theme_css_variables(hex)
    rgb = ColorMath.rgb(hex)
    File.read(Padrino.root('app/assets/stylesheets/theme.css'))[/:root \{(.*?)\}/m, 1].strip
        .sub(/--theme-500: [^;]+;/, "--theme-500: #{ColorMath.hex(rgb)};")
        .sub(/--theme-500-rgb: [^;]+;/, "--theme-500-rgb: #{rgb.join(', ')};")
  end

  # A theme colour white text can sit on: darkened, keeping its hue, to the lightest shade (in whole percents of
  # lightness and saturation) with min_contrast against white, or lightened to min_lightness if it's darker than that
  def clamp_color(hex, min_contrast: 2, min_lightness: 0.25)
    h, s, l = ColorMath.hsl(hex)
    s = (s * 100).round / 100.0
    if ColorMath.contrast(hex, '#fff') < min_contrast
      low = 0.0
      high = l
      7.times do
        mid = (low + high) / 2.0
        if ColorMath.contrast(ColorMath.hsl_to_hex(h, s, (mid * 100).round / 100.0), '#fff') >= min_contrast
          low = mid
        else
          high = mid
        end
      end
      ColorMath.hsl_to_hex(h, s, (low * 100).round / 100.0)
    elsif l < min_lightness
      ColorMath.hsl_to_hex(h, s, min_lightness)
    else
      hex
    end
  end

  def blurred_image_tag(image, width: nil, height: nil, full_size: '992x992', md_size: nil, css_class: 'w-100', id: nil)
    attrs = []
    attrs << %(class="#{css_class}") if css_class
    attrs << %(id="#{id}") if id
    attrs << %(style="aspect-ratio: #{width} / #{height}") if width && height
    attrs << %(src="#{u image.thumb('32x32').url}")
    attrs << %(data-src="#{u full_size == '1920x1920' ? image.url : image.thumb(full_size).url}")
    attrs << %(data-src-md="#{u image.thumb(md_size).url}") if md_size
    attrs << %{
    onload="if (this.dataset.src && !this.dataset.loaded) {
      var el = this;
      var img = new Image();
      var targetSrc = (el.dataset.srcMd && window.innerWidth < 992) ? el.dataset.srcMd : el.dataset.src;
      img.src = targetSrc;
      if (img.complete) {
        el.dataset.loaded = 'true';
        el.src = targetSrc;
      } else {
        el.style.filter = 'blur(8px)';
        img.onload = function() {
          el.dataset.loaded = 'true';
          el.src = targetSrc;
          el.style.filter = 'none';
        }
      }
    }"
  }
    %(<img #{attrs.join(' ')}>).html_safe
  end
end
