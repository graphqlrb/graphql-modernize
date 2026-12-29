# frozen_string_literal: true

# Writes calls of `field` and `argument` with old options in many layouts, and reads what such calls mean.
class RandomFields
  TEXTS = ['"null: true, required: true"', "'a, b) # no'", "\"é\#{1 + 1}名\"", "%(x (y) null: true)", '"a" "b"',
           "[1, 2].map { |x| x }.to_s", "<<~T", "<<~T"].freeze
  HEREDOC = ["    null: true, # no", "  T"].freeze
  OLD = { null: true, required: true, function: nil, field: nil }.freeze

  # Records the calls without the options that change nothing.
  class Calls
    def self.of(source) = new.tap { |calls| calls.instance_eval(source) }.list

    def list = @list ||= []
    def types = Struct.new(:String, :Int).new(String, Integer) # rubocop:disable Naming/MethodName

    def field(*arguments, **options, &block)
      options = options.reject { |name, value| OLD.key?(name) && OLD[name] == value }
      list << [arguments, options.transform_keys { |name| name == :property ? :method : name }.sort_by(&:first)]
      block&.call
    end
    alias argument field
  end

  def initialize(seed)
    @random = Random.new(seed)
    @comments = 0
  end

  def to_s = Array.new(4) { |index| chance(0.2) ? "  #{comment}" : field(index) }.join(chance(0.2) ? "\n\n" : "\n")

  private

  def chance(probability) = @random.rand < probability # rubocop:disable Naming/PredicateMethod
  def pick(items) = items.sample(random: @random)
  def comment = "# c#{@comments += 1} null: true, x"

  def option(name, value)
    pick(["#{name}: #{value}", "#{name}: #{value}", ":#{name} => #{value}", "\"#{name}\": #{value}"])
  end

  def field(index)
    options = [option(:null, pick(%w[true true false]))]
    options << option(:description, pick(TEXTS)) if chance(0.4)
    options << option(:deprecation_reason, pick(TEXTS)) if chance(0.2)
    options << option(:property, ":other") if chance(0.2)
    options << option(:function, "nil") if chance(0.2)
    options << option(:field, "nil") if chance(0.2)
    call("field", ":f#{index}", options, "  ", chance(0.4) ? [argument, argument].take(pick([1, 2])) : [])
  end

  def argument
    options = [option(:required, pick(%w[true true false]))]
    options << option(:description, pick(TEXTS)) if chance(0.4)
    call("argument", ":a", options, "    ", [])
  end

  def call(method, name, options, indent, block)
    items = [name, pick(["types.String", "String", "[types.Int]", "[String, null: true]"])]
    items << pick(TEXTS) if chance(0.2)
    items.concat(options.shuffle(random: @random))
    list = items.each_cons(2).map { |item, _| "#{item}#{separator("#{indent}  ")}" }.join + items.last
    parentheses = chance(0.4)
    list = "(#{pick([list, " #{list} ", "\n#{indent}  #{list}\n#{indent}", "#{list},"])})" if parentheses
    source = "#{method}#{' ' unless parentheses}#{list}"
    braces = parentheses && chance(0.4)
    source += "#{braces ? ' {' : ' do'}\n#{block.join("\n")}\n#{indent}#{braces ? '}' : 'end'}" if block.any?
    with_heredocs("#{indent}#{source}#{" #{comment}" if chance(0.2)}")
  end

  def separator(indent)
    pick([", ", ", ", ",", " , ", ",\n#{indent}", ", #{comment}\n#{indent}", ",\n#{indent}#{comment}\n#{indent}"])
  end

  # Blocks have theirs already.
  def with_heredocs(source)
    lines = source.lines(chomp: true)
    lines.each_with_index.flat_map do |line, index|
      lines[index + 1] == HEREDOC.first ? [line] : [line, *(HEREDOC * line.scan("<<~T").size)]
    end.join("\n")
  end
end
