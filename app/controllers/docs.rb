Dandelion::App.controller do
  get '/docs/question' do
    @sent = true
    partial :'docs/question'
  end

  get '/docs/ask' do
    @question = params[:q].to_s.strip
    @question = @question.empty? ? nil : @question[0, 2000]
    @title = @question || t('controllers.docs.ask_title')
    erb :'docs/ask'
  end

  post '/docs/question' do
    sign_in_required!
    halt 400 unless params[:question]

    Mailer.deliver(
      to: Account.and(admin: true),
      subject: "[Question] #{current_account.name}",
      text: [
        params[:question],
        '',
        "Account: #{ENV['BASE_URI']}/u/#{current_account.username}",
        "Email: #{current_account.email}"
      ].join("\n"),
      reply_to: current_account.email
    )

    200
  end

  get '/docs' do
    redirect '/docs/events'
  end

  get '/docs/:slug' do
    redirect '/docs/integrations' if %w[zapier mcp].include?(params[:slug])

    names = { 'integrations' => t('controllers.docs.integrations_name') }
    pages = %w[events organisations gatherings mailer integrations private_sessions].filter_map do |slug|
      path = File.expand_path("app/views/docs/md/#{slug}.md", Padrino.root)
      next unless File.exist?(path)

      name = names[slug] || slug.humanize
      page = docs_html(md(DocClaims.strip(File.read(path)), trusted: true), slug: slug, name: name)
      { slug: slug, name: name, html_body: page[:html], headings: page[:headings], sections: page[:sections] }
    end

    @doc_page = pages.find { |page| page[:slug] == params[:slug] }
    halt 404 unless @doc_page

    @doc_pages = pages.map { |page| page.slice(:slug, :name) }
    @doc_search_index = pages.each_with_index.flat_map do |page, page_index|
      page[:sections].map do |section|
        href = section[:headingId] == page[:slug] ? "/docs/#{page[:slug]}" : "/docs/#{page[:slug]}##{section[:headingId]}"
        section.merge(slug: page[:slug], pageName: page[:name], pageIndex: page_index, href: href)
      end
    end

    @title = t('controllers.docs.page_title', name: @doc_page[:name])
    erb :'docs/doc_page'
  end
end
