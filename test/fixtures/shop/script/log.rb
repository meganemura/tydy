# Outside the Steepfile's check.
File.open("shop.log", "a") { |log| log.puts(:open, Label.new("tea").tag(1)) }
