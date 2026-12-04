Dandelion::App.helpers do
  # A GET can be sent with the viewer's session by another site's link or an <img> on any page, so a route whose links
  # people have (an email's unsubscribe link, an old bookmark) is defined for GET and POST in one block
  # (%w[get post].each do |verb| send(verb, path) ...), the lookups and permission checks first, then this, then what it
  # does: a GET halts here with a page that asks, whose button POSTs to the same path, and a POST carries on. So the page
  # and the action can't check different things. The query is dropped (a link token in it has signed them in already):
  # pass what the POST still needs, like an unsubscribe token, as hidden. nav is the organisation, activity, local
  # group, event or gathering the page is about, whose nav it shows (<plural>/_nav, which takes the record by its
  # singular name)
  def confirm_by_post!(question, button:, cancel_path: '/', hidden: {}, nav: nil)
    return if request.post?

    @question = question
    @button = button
    @cancel_path = cancel_path
    @hidden = hidden
    @confirm_nav = nav
    halt erb(:confirm_by_post)
  end

  def confirm_by_post_nav(record)
    name = record.class.name.underscore
    locals = { name.to_sym => record }
    locals[:membership] = @membership if record.is_a?(Gathering)
    partial :"#{name.pluralize}/nav", locals: locals
  end
end
