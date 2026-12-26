# Caps how often requests that anyone can make have Dandelion email the same address: sign in codes, the tickets of
# bookings made for someone who isn't signed in as them or an event's admin sends them, and being added to gatherings. It counts by recipient, not by IP, as a botnet's requests
# come from many IPs but a flood aimed at one person all goes to the same address. Counts are kept in Rack::Attack's
# cache (Redis), by a hash of the address, in fixed windows; if Redis is down, nothing is limited
module RecipientLimit
  LIMITS = {
    sign_in_code: { limit: 5, period: 1.hour },
    guest_booking: { limit: 10, period: 1.hour },
    # Tickets an event's admin creates for someone or resends them. In the two years to December 2026 no one was created
    # more than 9 in an hour
    ticket_from_organiser: { limit: 10, period: 1.hour },
    # Being told they've been added to a gathering, which removing and adding them again would repeat. In the year to
    # December 2026 no one added more than 2 people in a day
    added_to_gathering: { limit: 5, period: 1.day }
  }.freeze

  def self.sign_in_code_withheld_message
    I18n.t('lib.recipient_limit.sign_in_code_withheld')
  end

  # Counts one more for the address, and says whether that's still within the limit
  def self.allow?(kind, email)
    limit = LIMITS.fetch(kind)
    Rack::Attack.cache.count("recipient:#{kind}:#{Digest::SHA256.hexdigest(email.to_s.downcase.strip)}", limit[:period]) <= limit[:limit]
  end
end
