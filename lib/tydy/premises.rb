# frozen_string_literal: true
# rbs_inline: enabled

module Tydy
  # Links a saved report to names and locations in a plan. These are
  # review aids only. A missing link cannot rule out a dependency.
  class Premises
    # @rbs @names: Array[String]
    # @rbs @locations: Array[String]

    # @rbs names: Array[String]
    # @rbs locations: Array[String]
    def initialize(names, locations) #: void
      @names = names.map { _1.delete_prefix("::") }
      @locations = locations
    end

    # @rbs file: String
    def review(file) #: Array[Hash[Symbol, untyped]]
      matches = [] #: Array[Hash[Symbol, untyped]]
      total = 0
      File.foreach(file) do |line|
        total += 1
        row = JSON.parse(line)
        raise ArgumentError, "#{file}:#{total}: expected a JSON object" unless row.is_a?(Hash)
        matches << { premise: { row: total, evidence: row } } if linked?(row)
      rescue JSON::ParserError
        raise ArgumentError, "#{file}:#{total}: invalid JSON"
      end
      matches << { premises: { matched: matches.size, unmatched: total - matches.size } }
    rescue SystemCallError => e
      raise ArgumentError, e.message
    end

    # @rbs row: Hash[String, untyped]
    def linked?(row) #: bool
      return true if mentions?(row)
      declarations = row["declarations"]
      return false unless declarations.is_a?(Array)
      declarations.any? { _1.is_a?(Hash) && mentions?(_1) }
    end

    # @rbs row: Hash[String, untyped]
    def mentions?(row) #: bool
      return true if @locations.include?("#{row["path"]}:#{row["line"]}")
      return true if @locations.include?(row["at"].to_s) || @locations.include?(row["site"].to_s)
      # A subject can name the result, a parameter or a yield of a method.
      %w[method subject of types subjects].any? do |key|
        value = row[key]
        subjects = value.is_a?(Array) ? value : [value] #: Array[untyped]
        subjects.any? do |subject|
          subject.is_a?(String) && subject.split.any? { @names.include?(_1.delete_prefix("::")) }
        end
      end
    end
  end
end
