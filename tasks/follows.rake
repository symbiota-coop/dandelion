namespace :follows do
  # Once, after the deploy that stopped joining a gathering making follows between members who weren't let in
  desc "Remove the follows joining a gathering made between members who weren't let in (DRY_RUN=1 only counts them)"
  task remove_made_by_joining_without_being_let_in: :environment do
    if ENV['DRY_RUN']
      puts "#{Follow.made_by_joining_without_being_let_in.count} follow(s) would be removed"
    else
      puts "#{Follow.remove_made_by_joining_without_being_let_in!} follow(s) removed"
    end
  end
end
