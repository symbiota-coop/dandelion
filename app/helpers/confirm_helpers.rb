Dandelion::App.helpers do
  # A GET can be sent with the viewer's session by another site's link or an <img> on any page, so a GET route whose
  # links people have (an email's unsubscribe link, an old bookmark) only asks, and the button POSTs to the same path,
  # where the route does it. The query is dropped (a link token in it has signed them in already): pass what the POST
  # still needs, like an unsubscribe token, as hidden. nav is the organisation, activity, local group, event or gathering
  # the page is about, whose nav it shows (<plural>/_nav, which takes the record by its singular name)
  def confirm_by_post(question, button:, cancel_path: '/', hidden: {}, nav: nil)
    @question = question
    @button = button
    @cancel_path = cancel_path
    @hidden = hidden
    @confirm_nav = nav
    erb :confirm_by_post
  end

  def confirm_by_post_nav(record)
    name = record.class.name.underscore
    locals = { name.to_sym => record }
    locals[:membership] = @membership if record.is_a?(Gathering)
    partial :"#{name.pluralize}/nav", locals: locals
  end
end
