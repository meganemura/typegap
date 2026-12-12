# Code that a reader would keep as is. typegap reports none of it: each line
# is a shape a rule once reported by mistake.
class Item
  attr_reader :name

  def initialize(name) = @name = name
  def to_s = name
end

Count = Integer

class Clean
  attr_reader :status, :name, :note, :flag, :items, :table, :numbers, :key

  def initialize
    @key = 1
    @status = :open
    @name = ""
    @note = nil
    @flag = nil
    @items = []
    @table = {}
    @numbers = []
    @cache = nil
  end

  def run
    # RBS types Hash#[] and Array#first as never nil; they are nil when the key or element is missing.
    table[:a]&.succ
    items.first&.upcase
    first = items.first
    puts "empty" unless first
    value = table[:a]
    value&.succ
    head = items.first
    puts head if head && head.empty?
    decoder = table[:decoder]
    result = decoder ? decoder.succ : 0
    puts result
    puts "none" if table[:a].nil?
    # An instance variable can be nil before it is set, whatever its type says.
    @cache ||= name
    # A literal on the right of || is a default for nil, not boolean logic: it keeps false.
    shown = note || "none"
    on = flag.nil? ? false : flag
    # An assertion on a literal widens its type, as a later `widened = true` needs.
    widened = false #: bool
    if name == "init"
      [] #: Array[String]
    else
      [name]
    end
    # A conversion with a block does something the bare call does not.
    pairs = items.to_h { [_1, 1] }
    "#{name}: #{note || "-"}, #{Item.new(name)}, #{numbers.size}"
    case status
    when :open then 1
    when :closed then 2
    end
    case note
    when String then note
    end
    # A `when` that names a class through an alias handles that class.
    case key
    when Count then 1
    when Symbol then 2
    end
    sorted = numbers.sort
    by_size = items.sort_by(&:size)
    return if on
    upcased = name.upcase
    p [shown, pairs, upcased, sorted, by_size, widened]
  end
end

class Mappings
  def defaults(values)
    values.map do |attrs|
      if attrs.is_a?(String) || !(attrs.is_a?(Hash) || attrs.nil?)
        next attrs
      end
      mapping = attrs || {}
      mapping
    end
  end
end

class FailureDetails
  def omitted(snapshot)
    count = snapshot ? snapshot["omitted"] : 0
    count if count&.positive?
  end

  def label(error)
    error.class.name || error.class.to_s
  end

  def module_label(mod)
    name = mod.name
    name || mod.to_s
  end
end

class Owners
  def row(index, own, named, hits)
    owner = own || named || hits.first
    [index, owner&.name]
  end
end

class Arguments
  def missing?(args, index)
    value = args.delete_at(index)
    value.nil? || value.start_with?("--")
  end

  def text(args, index)
    args.delete_at(index).to_s
  end

  def take(args, index)
    args.slice!(index) || "missing"
  end
end

class Totals
  def record(table, count)
    held = @tables[table.name]
    @tables[table.name] = held ? held + count : count
  end

  def date(parts)
    year, month, day = parts[:year], parts[:month], parts[:day]
    return unless year && month && day

    year
  end
end

class Inputs
  def pair(args)
    a = args.shift
    b = args.shift
    raise "missing A" unless a
    raise "missing B" unless b
    [a, b]
  end

  def summary(counts, key)
    count = counts[key]
    rows, pairs = count ? [count, count * 2] : [0, 0]
    shown = count ? count.to_s : "missing"
    [rows, pairs, shown]
  end

  def column?(match, columns)
    table, column = match[1], match[2]
    return false unless columns && columns.include?(table)

    column.nil? || columns.include?(column)
  end

  def rule(rules, key, enabled)
    handler = rules[key] || (->(n) { n.positive? } if enabled)
    raise "missing rule" unless handler
    handler.call(1)
  end
end
