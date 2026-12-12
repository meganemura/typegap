# frozen_string_literal: true
# rbs_inline: enabled

module Typegap
  # The rules that read one Ruby file's typing. Each rule reports code that
  # the inferred types make unnecessary, impossible, or easy to misuse. In a
  # codebase typed with RBS, most of these are places where the type and the
  # code disagree: either the check is dead, or the type says too much.
  #
  # It reads Steep's typing and the RBS definitions; it does not infer types
  # of its own, and it never changes a file.
  class SourceCheck
    include TypeFacts

    # RBS core types these as never nil although they return nil (Hash#[] on
    # a missing key, Array#first on an empty array, Thread#join on a
    # timeout). Trusting them would report the very nil checks that keep the
    # code safe.
    NIL_HIDING_CALLS = %i[[] first last join dig find detect max min max_by min_by pop shift sample match fetch_values at].freeze #: Array[Symbol]

    BASE_TO_S = %w[::Object ::Kernel ::BasicObject].freeze #: Array[String]
    CONVERSIONS = { to_s: "::String", to_str: "::String", to_i: "::Integer", to_int: "::Integer", to_f: "::Float",
                    to_sym: "::Symbol", to_a: "::Array", to_ary: "::Array", to_h: "::Hash", to_hash: "::Hash" }.freeze #: Hash[Symbol, String]
    KERNEL_CONVERSIONS = { String: "::String", Integer: "::Integer", Float: "::Float", Array: "::Array", Hash: "::Hash" }.freeze #: Hash[Symbol, String]
    VALUE_CLASSES = %w[::String ::Array ::Hash ::Set].freeze #: Array[String]
    COLLECTIONS = %w[::Array ::Hash ::Set].freeze #: Array[String]
    BLOCKS = %i[block numblock itblock].freeze #: Array[Symbol]
    ITERATORS = %i[each each_with_index each_pair each_key each_value tap].freeze #: Array[Symbol]

    # @rbs @path: String
    # @rbs @rules: Array[String]
    # @rbs @found: Array[Finding]
    # @rbs @ancestors: Hash[String, Array[String]?]

    # @rbs path: String
    # @rbs typing: untyped
    # @rbs builder: untyped
    # @rbs rules: Array[String]
    def initialize(path, typing, builder, rules) #: void
      @path = path
      @typing = typing
      @builder = builder
      @rules = rules
      @found = []
      @ancestors = {}
      @definitions = {}
      @deciders = {}
      @deciders.compare_by_identity
      @untrusted = {}
      @untrusted.compare_by_identity
      @false_excluded = {}
      @false_excluded.compare_by_identity
      # A false assertion can make a real branch look unreachable. Discard
      # that evidence even when the caller did not select FalseAssertion.
      @typing.errors.each do |error|
        @untrusted[error.node] = true if error.is_a?(Steep::Diagnostic::Ruby::FalseAssertion)
      end
    end

    #: () -> Array[Finding]
    def findings
      walk(@typing.source.node, nil, [], false)
      steep_hidden
      @found
    end

    private

    # @rbs node_or_loc: untyped
    # @rbs rule: String
    # @rbs message: String
    #: (untyped, String, String) -> void
    def add(node_or_loc, rule, message)
      return unless @rules.include?(rule)

      loc = node_or_loc.is_a?(Parser::AST::Node) ? node_or_loc.loc.expression : node_or_loc
      @found << Finding.new(path: @path, line: loc.line, column: loc.column + 1, rule: rule, message: message)
    end

    # @rbs node: untyped
    #: (untyped) -> String
    def src(node) = node.loc.expression.source.lines.first.chomp

    # @rbs node: untyped
    # @rbs parent: untyped
    # @rbs nesting: Array[String]
    # @rbs singleton: bool
    #: (untyped, untyped, Array[String], bool) -> void
    def walk(node, parent, nesting, singleton)
      return unless node.is_a?(Parser::AST::Node)

      check(node, parent, nesting, singleton)
      case node.type
      when :begin, :kwbegin
        node.children.each_with_index do |previous, index|
          following = node.children[index + 1] or next
          mark_hidden_read(previous, node.children, index + 1)
          mark_guarded_default(previous, following) if previous.type == :if
        end
        node.children.each { walk(_1, node, nesting, singleton) }
      when :class, :module
        inner = nesting + [node.children[0].loc.expression.source.delete_prefix("::")]
        node.children.drop(1).each { walk(_1, node, inner, false) }
      when :sclass
        node.children.drop(1).each { walk(_1, node, nesting, true) }
      else
        node.children.each { walk(_1, node, nesting, singleton) }
      end
    end

    # @rbs node: untyped
    # @rbs parent: untyped
    # @rbs nesting: Array[String]
    # @rbs singleton: bool
    #: (untyped, untyped, Array[String], bool) -> void
    def check(node, parent, nesting, singleton)
      case node.type
      when :csend then safe_navigation(node)
      when :send then send_rules(node, parent)
      when :if
        condition(node.children[0], :condition)
        node.children.drop(1).compact.each { @deciders[_1] = [node.children[0]] }
      when :while, :until then condition(node.children[0], :condition)
      when :and then condition(node.children[0], :and)
      when :or then or_rules(node)
      when :dstr, :dsym then interpolation(node)
      when :case
        case_rules(node)
        node.children.drop(1).compact.each { @deciders[_1] = [node.children[0], *_1.children] }
      # rbs-inline reads `C = v #: T` to write the constant's type, so that
      # assertion is needed even when Steep infers the same type.
      when :assertion then assertion(node) unless parent&.type == :casgn
      when :splat then splat(node)
      when :def then def_rules(node, nesting, singleton)
      when :defs then def_rules(node, nesting, true)
      else block_rules(node, parent) if BLOCKS.include?(node.type)
      end
    end

    # --- types ---

    # A conditional can hide a missing lookup when Steep keeps only the
    # other arm's type, as in `count = data ? data[key] : 0`.
    # @rbs node: untyped
    #: (untyped) -> bool
    def hidden_value?(node)
      return false unless node
      return true if @untrusted[node] || node.type == :ivar
      return hidden_value?(node.children.first) if node.type == :begin && node.children.size == 1
      return node.children.drop(1).any? { hidden_value?(_1) } if node.type == :if
      # A conditional fallback can itself fall through, even when the
      # lookup on the left has a non-nullable signature.
      if node.type == :or
        left, fallback = node.children
        fallback = fallback.children.first while fallback.type == :begin && fallback.children.size == 1
        return true if fallback.type == :if && fallback.children.drop(1).include?(nil) && hidden_value?(left)

        return hidden_value?(fallback)
      end
      return false unless %i[send csend].include?(node.type)

      receiver, method = node.children
      return true if NIL_HIDING_CALLS.include?(method)
      # Array removal at an out-of-range index returns nil even though
      # RBS gives the single-index overload the array's element type.
      if receiver && node.children.size == 3 && %i[delete_at slice!].include?(method)
        return members(raw_type(receiver)).any? do |type|
          name = instance_name(type)
          name && method_owner(name, method) == "::Array"
        end
      end
      return false unless method == :name && receiver

      # Only Module#name hides nil for anonymous modules and classes.
      # A project's own #name can still promise a String.
      members(raw_type(receiver)).any? do |type|
        if type.is_a?(Steep::AST::Types::Name::Singleton)
          singleton_definition(type.name.to_s)&.methods&.[](:name)&.defined_in&.to_s == "::Module"
        else
          name = instance_name(type)
          name && method_owner(name, :name) == "::Module"
        end
      end
    end

    # In `x = items.first; return unless x`, the guard needs the same
    # protection as `return unless items.first`.
    #: (untyped assignment, Array[untyped] statements, Integer start) -> void
    def mark_hidden_read(assignment, statements, start)
      if assignment.type == :masgn
        left, right = assignment.children
        # A splat or nested target changes the pairing of names and values.
        return unless left.type == :mlhs && right.type == :array && left.children.size == right.children.size
        return unless left.children.all? { _1.type == :lvasgn } && right.children.none? { _1.type == :splat }

        names = left.children.map { _1.children.first }
        return unless names.uniq == names

        names.zip(right.children).each { |name, value| mark_guards(name, statements, start) if hidden_value?(value) }
      elsif assignment.type == :lvasgn
        name, value = assignment.children
        mark_group_key(statements[start], name, value)
        mark_guards(name, statements, start) if hidden_value?(value)
      end
    end

    # Hash iteration yields the actual group_by keys. A missing array
    # element can therefore reach the key parameter, but never the group.
    #: (untyped block, Symbol? local, untyped groups) -> void
    def mark_group_key(block, local, groups)
      return unless block.type == :block && groups

      call, args, body = block.children
      receiver, method = call.children
      return unless call.type == :send && call.children.size == 2 && body
      return unless (method == :each_key && args.children.size == 1) || (%i[each each_pair].include?(method) && args.children.size == 2)
      return if local && !(receiver&.type == :lvar && receiver.children.first == local)

      parameter = args.children.first
      return unless %i[arg procarg0].include?(parameter&.type) && missing_group_key?(groups)

      name = parameter.children.first
      if body.type == :begin
        mark_guards(name, body.children, 0)
      else
        mark_first_read(name, body)
        # An earlier arm may inspect the group before an elsif tests the key.
        while body&.type == :if && !mentions_local?(body.children.first, name)
          body = body.children.last
          mark_first_read(name, body) if body&.type == :if
        end
      end
    end

    #: (untyped node, Symbol name) -> bool
    def mentions_local?(node, name)
      return false unless node.is_a?(Parser::AST::Node)
      return true if %i[lvar lvasgn].include?(node.type) && node.children.first == name

      node.children.any? { mentions_local?(_1, name) }
    end

    #: (untyped groups) -> bool
    def missing_group_key?(groups)
      # For &:first there is no receiver node for the row. Only infer it
      # from Array, where the first type argument is the yielded element.
      if groups.type == :send
        receiver, method, arg = groups.children
        return false unless method == :group_by && arg&.type == :block_pass

        symbol = arg.children.first
        return false unless symbol&.type == :sym && %i[first last].include?(symbol.children.first)

        type = raw_type(receiver)
        return instance_name(type) == "::Array" && instance_name(type.args.first) == "::Array"
      end
      return false unless BLOCKS.include?(groups.type)

      call, _, key = groups.children
      return false unless call.type == :send && call.children[1] == :group_by
      return false unless key&.type == :send && key.children.size == 2 && %i[first last].include?(key.children[1])

      source = instance_name(raw_type(call.children.first))
      row = instance_name(raw_type(key.children.first))
      !!(source && row && method_owner(source, :group_by) == "::Enumerable" && method_owner(row, key.children[1]) == "::Array")
    end

    # The caller may read several inputs before guarding each one. Keep
    # tracking a lookup across simple assignments and unrelated guards.
    #: (Symbol name, Array[untyped] statements, Integer start) -> void
    def mark_guards(name, statements, start)
      start.upto(statements.size - 1) do |index|
        statement = statements[index]
        mark_first_read(name, statement)
        case statement.type
        when :lvasgn, :masgn
          return if invalidates_lookup?(statement, name)
        when :if
          next if skips_missing_lookup?(statement, name)

          return if invalidates_lookup?(statement, name, reads: true)
        else
          return
        end
      end
    end

    # In `return if value && conflict?(value)`, a missing value skips
    # both the right operand and the return. The next guard can still
    # distinguish it from a value that did not conflict.
    #: (untyped guard, Symbol name) -> bool
    def skips_missing_lookup?(guard, name)
      condition, branch, other = guard.children
      return false if other || !branch || condition.type != :and

      left = condition.children.first
      return false unless left.type == :lvar && left.children.first == name

      last = branch.type == :begin ? branch.children.last : branch
      %i[return next break].include?(last&.type) && !invalidates_lookup?(condition, name)
    end

    #: (untyped node, Symbol name, ?reads: bool) -> bool
    def invalidates_lookup?(node, name, reads: false)
      return false unless node.is_a?(Parser::AST::Node)
      return true if BLOCKS.include?(node.type) || %i[def defs class module for match_pattern match_pattern_p].include?(node.type)
      return true if (node.type == :lvasgn || (reads && node.type == :lvar)) && node.children.first == name

      node.children.any? { invalidates_lookup?(_1, name, reads: reads) }
    end

    #: (Symbol name, untyped following) -> void
    def mark_first_read(name, following)
      read = following
      # In `result = x ? use(x) : fallback`, the guard runs before the write.
      read = read.children[1] if %i[lvasgn masgn].include?(read.type)
      # In table[key] = old ? old + value : value, skip only a receiver
      # and index that cannot reassign the local before its guard.
      if read&.type == :send && read.children[1] == :[]=
        receiver, _, key, value = read.children
        simple = %i[lvar ivar int sym str]
        return unless read.children.size == 4 && receiver && simple.include?(receiver.type)
        return unless simple.include?(key.type) ||
          (key.type == :send && key.children.size == 2 && key.children.first && simple.include?(key.children.first.type))

        read = value
      end
      # A guard can be inside a receiver, as in [x && label].compact.
      # Parentheses and type assertions do not change the order of reads.
      while read
        case read.type
        when :array
          # Skip only expressions that cannot reassign the local.
          read = read.children.find do |item|
            !%i[int float str sym true false nil lvar].include?(item.type) ||
              (item.type == :lvar && item.children.first == name)
          end
        when :begin
          break unless read.children.size == 1

          read = read.children.first
        when :send, :csend
          receiver, method, argument = read.children
          # A slice can guard a missing upper bound. Its receiver and the
          # lower bound run first and may already have changed the local.
          if method == :[] && read.children.size == 3 && %i[irange erange].include?(argument.type) &&
             !invalidates_lookup?(receiver, name, reads: true)
            read = argument
          elsif read.children.size > 2 && !invalidates_lookup?(receiver, name, reads: true)
            # The first argument that touches the local can guard a
            # missing lookup. An earlier write or block stops the search.
            read = read.children.drop(2).find { invalidates_lookup?(_1, name, reads: true) }
          else
            read = receiver
          end
        when :irange, :erange
          lower, upper = read.children
          read = invalidates_lookup?(lower, name, reads: true) ? lower : upper
        when :and, :or
          # In `skip || result.nil?`, skip leaves the lookup untouched.
          left, right = read.children
          read = invalidates_lookup?(left, name, reads: true) ? left : right
        when :if, :while, :until, :assertion
          read = read.children.first
        else
          break
        end
      end
      @untrusted[read] = true if read&.type == :lvar && read.children[0] == name
    end

    # Steep can keep bool after a negated guard ending in next. Follow
    # only the immediate default so an intervening write cannot invalidate it.
    #: (untyped guard, untyped following) -> void
    def mark_guarded_default(guard, following)
      condition, branch, other = guard.children
      return if other || !branch

      last = branch.type == :begin ? branch.children.last : branch
      return unless last&.type == :next

      value = following.type == :lvasgn ? following.children[1] : following
      value = value.children.first if value&.type == :assertion
      return unless value&.type == :or

      left = value.children.first
      return unless left.type == :lvar

      @false_excluded[left] = true if guard_on_false(condition, left.children.first)
    end

    # nil means the condition could do something other than test this local.
    #: (untyped node, Symbol name) -> bool?
    def guard_on_false(node, name)
      receiver, method, argument = node.children
      case node.type
      when :begin
        guard_on_false(receiver, name) if node.children.size == 1
      when :or, :and
        left = guard_on_false(receiver, name)
        return nil if left.nil?
        return true if node.type == :or && left
        return false if node.type == :and && !left

        guard_on_false(node.children[1], name)
      when :send
        if method == :! && receiver && node.children.size == 2
          result = guard_on_false(receiver, name)
          return result.nil? ? nil : !result
        end
        return nil unless receiver&.type == :lvar && receiver.children.first == name
        return false if method == :nil? && !argument
        return nil unless method == :is_a? && argument&.type == :const && node.children.size == 3

        type = type_of(argument)
        ancestors("::FalseClass")&.include?(type.name.to_s) if type.is_a?(Steep::AST::Types::Name::Singleton)
      end
    end

    # @rbs node: untyped
    #: (untyped) -> untyped
    def type_of(node)
      return nil if node.nil?
      return nil if hidden_value?(node)
      # Assignment returns its right hand side. Steep can drop nil from
      # the type of `a, b = pair` when it unpacks an optional tuple.
      return type_of(node.children.last) if %i[lvasgn masgn].include?(node.type) && node.children.size == 2
      return type_of(node.children[0]) if node.type == :begin && node.children.size == 1

      raw_type(node)
    end

    # @rbs node: untyped
    #: (untyped) -> untyped
    def raw_type(node)
      @typing.type_of(node: node)
    rescue StandardError
      nil
    end

    # @rbs name: String
    #: (String) -> Array[String]?
    def ancestors(name)
      return @ancestors[name] if @ancestors.key?(name)

      @ancestors[name] = begin
        @builder.ancestor_builder.instance_ancestors(RBS::TypeName.parse(name)).ancestors.map { _1.name.to_s }
      rescue StandardError
        nil
      end
    end

    # @rbs name: String
    #: (String) -> untyped
    def instance_definition(name)
      return @definitions[name] if @definitions.key?(name)

      @definitions[name] = begin
        @builder.build_instance(RBS::TypeName.parse(name))
      rescue StandardError
        nil
      end
    end

    # @rbs name: String
    #: (String) -> untyped
    def singleton_definition(name)
      @builder.build_singleton(RBS::TypeName.parse(name))
    rescue StandardError
      nil
    end

    # @rbs name: String
    #: (String) -> bool
    def class_entry?(name)
      @builder.env.class_decls[RBS::TypeName.parse(name)].is_a?(RBS::Environment::ClassEntry)
    rescue StandardError
      false
    end

    # @rbs type_name: String
    # @rbs method: Symbol
    #: (String, Symbol) -> String?
    def method_owner(type_name, method)
      instance_definition(type_name)&.methods&.[](method)&.defined_in&.to_s
    end

    # An alias such as `class Count = ::Integer` resolves to the class it names,
    # because ancestor lists hold only real class names.
    # @rbs node: untyped
    #: (untyped) -> String?
    def const_name(node)
      type = raw_type(node)
      type.is_a?(Steep::AST::Types::Name::Singleton) ? @builder.env.normalize_module_name(type.name).to_s : nil
    end

    # --- nil and conditions ---

    # @rbs node: untyped
    #: (untyped) -> void
    def safe_navigation(node)
      receiver = node.children[0]
      type = type_of(receiver)
      return unless never_nil?(type)

      add(node, "UnnecessarySafeNavigation", "`#{src(receiver)}` is `#{type}`, never nil, so `&.` is not needed")
    end

    # @rbs node: untyped
    # @rbs parent: untyped
    #: (untyped, untyped) -> void
    def send_rules(node, parent)
      receiver, name, *args = node.children
      nil_check(node, receiver, name, args)
      type_check(node, receiver, name, args)
      boolean_compare(node, receiver, name, args)
      conversion(node, receiver, name, args) unless parent && BLOCKS.include?(parent.type) && parent.children[0] == node
      literal_comparison(node, receiver, name, args)
      unused_result(node, parent, receiver, name)
      void_used(node, parent)
      untyped_call(node, receiver)
      sort_comparable(node, parent, receiver, name, args)
    end

    # @rbs node: untyped
    # @rbs receiver: untyped
    # @rbs name: Symbol
    # @rbs args: Array[untyped]
    #: (untyped, untyped, Symbol, Array[untyped]) -> void
    def nil_check(node, receiver, name, args)
      return unless receiver
      return unless (name == :nil? && args.empty?) || (%i[== !=].include?(name) && args[0]&.type == :nil)

      type = type_of(receiver)
      return unless never_nil?(type)

      add(node, "UnnecessaryNilCheck", "`#{src(receiver)}` is `#{type}`, never nil, so this check is always the same")
    end

    # @rbs cond: untyped
    # @rbs kind: Symbol
    #: (untyped, Symbol) -> void
    def condition(cond, kind)
      return if cond.nil? || %i[true false].include?(cond.type)
      # UnnecessaryNilCheck and UnnecessarySafeNavigation report these.
      return if (cond.type == :send && cond.children[1] == :nil?) || cond.type == :csend

      type = type_of(cond)
      return unless never_falsy?(type)
      return if members(type).all? { _1.is_a?(Steep::AST::Types::Literal) && _1.value == true }

      what = kind == :and ? "the left side of `&&`" : "this condition"
      add(cond, "AlwaysTruthyCondition", "`#{src(cond)}` is `#{type}`, never nil or false, so #{what} is always true (0 and \"\" are true in Ruby)")
    end

    # @rbs node: untyped
    #: (untyped) -> void
    def or_rules(node)
      left, right = node.children
      type = type_of(left)
      return unless type

      if never_falsy?(type)
        add(node, "UnnecessaryDefault", "`#{src(left)}` is `#{type}`, never nil or false, so the right side of `||` is never used")
      elsif known?(type) && members(type).any? { can_be_false?(_1) } && members(type).any? { nil_type?(_1) } && !boolean_logic?(right)
        return if @false_excluded[left]

        add(node, "OrReplacesFalse", "`#{src(left)}` is `#{type}`; `||` replaces false as well as nil. Use `x.nil? ? default : x` to replace only nil")
      end
    end

    # `a&.x? || b&.y?` is logic, not a default: false there is meant to fall
    # through. `flag || true` is a default, and the very bug this rule is for.
    #
    # @rbs right: untyped
    #: (untyped) -> bool
    def boolean_logic?(right)
      return false if %i[true false].include?(right.type)

      type = type_of(right)
      type.nil? || !known?(type) || members(type).all? { bool_type?(_1) || nil_type?(_1) }
    end

    # @rbs node: untyped
    # @rbs receiver: untyped
    # @rbs name: Symbol
    # @rbs args: Array[untyped]
    #: (untyped, untyped, Symbol, Array[untyped]) -> void
    def type_check(node, receiver, name, args)
      if %i[is_a? kind_of?].include?(name) && receiver && args.size == 1
        class_check(node, receiver, args[0])
      elsif name == :=== && receiver&.type == :const && args.size == 1
        class_check(node, args[0], receiver)
      elsif name == :respond_to? && receiver && args.size == 1 && args[0].type == :sym
        respond_check(node, receiver, args[0].children[0])
      end
    end

    # @rbs node: untyped
    # @rbs value: untyped
    # @rbs const: untyped
    #: (untyped, untyped, untyped) -> void
    def class_check(node, value, const)
      klass = const_name(const) or return
      type = type_of(value)
      return unless type && known?(type) && !type.is_a?(Steep::AST::Types::Intersection)

      names = members(type).map { nil_type?(_1) ? "::NilClass" : instance_name(_1) }
      return if names.any?(&:nil?)

      lists = names.map { ancestors(_1.to_s) }
      return if lists.any?(&:nil?)

      if lists.all? { _1&.include?(klass) }
        add(node, "UnnecessaryTypeCheck", "`#{src(value)}` is `#{type}`, always a `#{klass}`, so this check is always true")
      elsif disjoint?(klass, names, lists)
        add(node, "UnnecessaryTypeCheck", "`#{src(value)}` is `#{type}`, never a `#{klass}`, so this check is always false")
      end
    end

    # Only classes can be disjoint: any object can include a module.
    #
    # @rbs klass: String
    # @rbs names: Array[String?]
    # @rbs lists: Array[Array[String]?]
    #: (String, Array[String?], Array[Array[String]?]) -> bool
    def disjoint?(klass, names, lists)
      return false unless class_entry?(klass) && names.all? { class_entry?(_1.to_s) }

      names.zip(lists).none? { |name, list| list&.include?(klass) || ancestors(klass)&.include?(name) }
    end

    # @rbs node: untyped
    # @rbs receiver: untyped
    # @rbs method: Symbol
    #: (untyped, untyped, Symbol) -> void
    def respond_check(node, receiver, method)
      type = type_of(receiver)
      name = instance_name(type) or return
      meth = instance_definition(name)&.methods&.[](method) or return
      return unless meth.accessibility == :public

      add(node, "UnnecessaryTypeCheck", "`#{src(receiver)}` is `#{type}`, which has a public `#{method}`, so `respond_to?` is always true")
    end

    # @rbs node: untyped
    # @rbs receiver: untyped
    # @rbs name: Symbol
    # @rbs args: Array[untyped]
    #: (untyped, untyped, Symbol, Array[untyped]) -> void
    def boolean_compare(node, receiver, name, args)
      return unless receiver && %i[== !=].include?(name) && %i[true false].include?(args[0]&.type)

      type = type_of(receiver)
      return unless type && known?(type) && members(type).all? { bool_type?(_1) }

      add(node, "UnnecessaryBooleanCompare", "`#{src(receiver)}` is `#{type}`, so compare it without `#{name} #{args[0].type}`")
    end

    # @rbs node: untyped
    # @rbs receiver: untyped
    # @rbs name: Symbol
    # @rbs args: Array[untyped]
    #: (untyped, untyped, Symbol, Array[untyped]) -> void
    def conversion(node, receiver, name, args)
      if receiver && args.empty? && (want = CONVERSIONS[name])
        type = type_of(receiver)
        return unless instance_name(type) == want

        add(node, "UnnecessaryConversion", "`#{src(receiver)}` is already `#{type}`, so `.#{name}` returns the same value")
      elsif receiver.nil? && args.size == 1 && (want = KERNEL_CONVERSIONS[name])
        type = type_of(args[0])
        return unless instance_name(type) == want

        add(node, "UnnecessaryConversion", "`#{src(args[0])}` is already `#{type}`, so `#{name}(...)` returns the same value")
      end
    end

    # [readable, value] for a literal node; nil for anything else.
    #
    # @rbs node: untyped
    #: (untyped) -> [bool, untyped]
    def literal_value(node)
      case node.type
      when :sym, :str, :int then [true, node.children[0]]
      when :nil then [true, nil]
      else [false, nil]
      end
    end

    # @rbs node: untyped
    # @rbs receiver: untyped
    # @rbs name: Symbol
    # @rbs args: Array[untyped]
    #: (untyped, untyped, Symbol, Array[untyped]) -> void
    def literal_comparison(node, receiver, name, args)
      return unless receiver && %i[== !=].include?(name) && args.size == 1

      readable, value = literal_value(args[0])
      return unless readable && !value.nil?

      type = type_of(receiver)
      return unless type && literal_union?(type) && !includes_literal?(type, value)

      add(node, "ImpossibleLiteralComparison",
          "`#{src(receiver)}` is `#{type}`, never `#{value.inspect}`, so `#{name}` is always #{name == :== ? "false" : "true"}")
    end

    # --- results ---

    # @rbs node: untyped
    # @rbs parent: untyped
    #: (untyped, untyped) -> bool
    def statement?(node, parent)
      !parent.nil? && %i[begin kwbegin].include?(parent.type) && !parent.children.last.equal?(node)
    end

    # @rbs node: untyped
    # @rbs parent: untyped
    # @rbs receiver: untyped
    # @rbs name: Symbol
    #: (untyped, untyped, untyped, Symbol) -> void
    def unused_result(node, parent, receiver, name)
      return unless statement?(node, parent) && receiver
      return if name.end_with?("!", "?", "=") || name == :freeze

      klass = instance_name(type_of(receiver))
      return unless klass && VALUE_CLASSES.include?(klass) && bang?(klass, name)

      add(node, "UnusedResult", "`#{src(node)}` returns a new #{klass.delete_prefix("::")} and its result is not used; `#{name}!` changes the receiver")
    end

    # @rbs klass: String
    # @rbs name: Symbol
    #: (String, Symbol) -> bool
    def bang?(klass, name) = instance_definition(klass)&.methods&.key?(:"#{name}!") || false

    # @rbs node: untyped
    # @rbs parent: untyped
    #: (untyped, untyped) -> void
    def void_used(node, parent)
      return unless parent && raw_type(node).is_a?(Steep::AST::Types::Void)

      # Not `return`: `return log(...)` is an early exit, not a use.
      used = case parent.type
             when :lvasgn, :ivasgn, :gvasgn, :cvasgn, :casgn, :op_asgn, :array, :pair, :dstr then true
             when :send, :csend then !parent.children[0].equal?(node)
             when :if then parent.children[0].equal?(node)
             else false
             end
      add(node, "VoidValueUsed", "`#{src(node)}` returns void, so its value means nothing here") if used
    end

    # @rbs node: untyped
    # @rbs receiver: untyped
    #: (untyped, untyped) -> void
    def untyped_call(node, receiver)
      return unless receiver && raw_type(receiver).is_a?(Steep::AST::Types::Any)

      add(node, "UntypedCall", "`#{src(receiver)}` is untyped, so Steep does not check `.#{node.children[1]}`")
    end

    # @rbs node: untyped
    # @rbs parent: untyped
    # @rbs receiver: untyped
    # @rbs name: Symbol
    # @rbs args: Array[untyped]
    #: (untyped, untyped, untyped, Symbol, Array[untyped]) -> void
    def sort_comparable(node, parent, receiver, name, args)
      return unless receiver && %i[sort sort! max min minmax].include?(name) && args.empty?
      return if parent && BLOCKS.include?(parent.type) && parent.children[0].equal?(node)

      type = type_of(receiver)
      return unless type.is_a?(Steep::AST::Types::Name::Instance) && %w[::Array ::Set].include?(type.name.to_s)

      element = type.args[0]
      return unless element && known?(element)

      kinds = members(element).map { class_name(_1) }
      return if kinds.any?(&:nil?)

      kinds.uniq!
      if kinds.size > 1 && !(kinds - %w[::Integer ::Float ::Rational]).empty?
        add(node, "SortWithoutComparable",
            "the elements are `#{element}`; `#{name}` raises ArgumentError when it compares two of these classes. Pass a block or `#{name}_by`")
      elsif kinds.size == 1 && BASE_TO_S.include?(method_owner(kinds[0].to_s, :<=>))
        add(node, "SortWithoutComparable", "`#{kinds[0]}` has only Object#<=>, so `#{name}` raises ArgumentError. Pass a block or `#{name}_by`")
      end
    end

    # @rbs node: untyped
    #: (untyped) -> void
    def interpolation(node)
      node.children.select { _1.type == :begin }.each do |part|
        expr = part.children[0] or next
        # `"#{x if c}"` means "" on purpose; `$1` is checked by the match before it.
        next if %i[if nth_ref].include?(expr.type)

        type = type_of(expr)
        next unless type && known?(type)

        interpolated(node, part, expr, type)
      end
    end

    # @rbs node: untyped
    # @rbs part: untyped
    # @rbs expr: untyped
    # @rbs type: untyped
    #: (untyped, untyped, untyped, untyped) -> void
    def interpolated(node, part, expr, type)
      name = instance_name(type)
      if node.type == :dstr && node.children.size == 1 && name == "::String"
        add(node, "UnnecessaryConversion", "`#{src(expr)}` is already `#{type}`, so `\"\#{...}\"` returns the same value")
      elsif nilable?(type)
        add(part, "RestrictInterpolation", "`#{src(expr)}` is `#{type}`; nil becomes an empty string here")
      elsif name && COLLECTIONS.include?(name)
        add(part, "RestrictInterpolation", "`#{src(expr)}` is `#{type}`; it prints in inspect form (`[...]`, `{...}`)")
      elsif name && BASE_TO_S.include?(method_owner(name, :to_s)) && class_entry?(name)
        add(part, "RestrictInterpolation", "`#{src(expr)}` is `#{type}`, which has no `to_s` of its own, so it prints as `#<#{name.delete_prefix("::")}>`")
      end
    end

    # --- case ---

    # @rbs node: untyped
    #: (untyped) -> void
    def case_rules(node)
      subject, *whens, else_body = node.children
      return unless subject

      type = type_of(subject)
      return unless type && known?(type) && type.is_a?(Steep::AST::Types::Union)

      conds = whens.flat_map { _1.children[0..-2] }
      return if conds.any? { _1.type == :splat }

      impossible_whens(subject, type, conds) if literal_union?(type)
      exhaustive(node, subject, type, conds) unless else_body
    end

    # @rbs subject: untyped
    # @rbs type: untyped
    # @rbs conds: Array[untyped]
    #: (untyped, untyped, Array[untyped]) -> void
    def impossible_whens(subject, type, conds)
      conds.each do |cond|
        readable, value = literal_value(cond)
        next unless readable && !value.nil? && !includes_literal?(type, value)

        add(cond, "ImpossibleLiteralComparison", "`#{src(subject)}` is `#{type}`, never `#{value.inspect}`, so this `when` never matches")
      end
    end

    # @rbs node: untyped
    # @rbs subject: untyped
    # @rbs type: untyped
    # @rbs conds: Array[untyped]
    #: (untyped, untyped, untyped, Array[untyped]) -> void
    def exhaustive(node, subject, type, conds)
      by_class = conds.any? { _1.type == :const }
      # nil falling through to the implicit nil of `case` is the Ruby idiom, not
      # a gap. A String member against `when "a"` is open-ended: only a
      # class-based case can miss a class.
      missing = members(type).reject do |member|
        nil_type?(member) || (member.is_a?(Steep::AST::Types::Name::Instance) && !by_class) || covered?(member, conds)
      end
      return if missing.empty? || missing.size == members(type).size

      add(node.loc.keyword, "CaseExhaustiveness",
          "`#{src(subject)}` is `#{type}`, but no `when` handles #{missing.map { "`#{_1}`" }.join(", ")} and there is no `else`")
    end

    # @rbs member: untyped
    # @rbs conds: Array[untyped]
    #: (untyped, Array[untyped]) -> bool
    def covered?(member, conds)
      conds.any? do |cond|
        readable, value = literal_value(cond)
        if readable
          (value.nil? && nil_type?(member)) || (member.is_a?(Steep::AST::Types::Literal) && member.value == value)
        elsif cond.type == :const && (klass = const_name(cond))
          name = class_name(member)
          # A `when` on a subclass handles part of the member: stay silent rather than guess.
          !name.nil? && (ancestors(name)&.include?(klass) || ancestors(klass)&.include?(name) || false)
        else
          true # a pattern this rule cannot read: assume it covers
        end
      end
    end

    # --- blocks, assertions, splats ---

    # When an array yields a union of arrays and tuples, Steep can give
    # the first parameter the whole row and the second nil. Ruby unpacks
    # the row, so even the first parameter may be missing.
    #: (untyped block, untyped collection) -> void
    def mark_destructured_rows(block, collection)
      call, args, body = block.children
      return unless body && members(collection).all? { instance_name(_1) == "::Array" }

      rows = members(collection).flat_map { members(_1.args.first) }
      return unless rows.any? { instance_name(_1) == "::Array" } && rows.any? { _1.is_a?(Steep::AST::Types::Tuple) }

      # each_with_index really does yield the whole row first. Where
      # there is no named second parameter, check for a single yield.
      single = %i[each map collect filter_map select filter reject find detect all? any? none? one? group_by partition].include?(call.children[1])
      if block.type == :numblock && args > 1 && single
        names = (1..args).map { |index| "_#{index}".to_sym }
      elsif block.type == :block
        first, second = args.children
        # Parser uses procarg0 for |row| but arg for |first,|.
        return unless first&.type == :arg
        if second&.type == :arg
          return unless nil_type?(raw_type(second))
        else
          return unless single && (!second || second.type == :restarg)
        end

        names = args.children.take_while { _1.type == :arg }.map { _1.children.first }
      else
        return
      end

      statements = body.type == :begin ? body.children : [body]
      names.each_with_index do |name, index|
        mark_row_guards(statements, name, index.zero?)
      end
    end

    #: (Array[untyped] statements, Symbol name, bool first) -> void
    def mark_row_guards(statements, name, first)
      statements.each do |statement|
        return if invalidates_lookup?(statement, name)

        mark_row_reads(statement, name, first)
      end
    end

    # A row may be read repeatedly, including in a modifier condition.
    # Preserve narrower types that Steep inferred from a guard.
    #: (untyped node, Symbol name, bool first) -> void
    def mark_row_reads(node, name, first)
      return unless node.is_a?(Parser::AST::Node)

      if node.type == :lvar && node.children.first == name
        type = raw_type(node)
        hidden = first ? members(type).any? { _1.is_a?(Steep::AST::Types::Tuple) } : nil_type?(type)
        @untrusted[node] = true if hidden
      else
        node.children.each { mark_row_reads(_1, name, first) }
      end
    end

    # @rbs node: untyped
    # @rbs parent: untyped
    #: (untyped, untyped) -> void
    def block_rules(node, parent)
      send = node.children[0]
      return unless send.type == :send

      receiver, name = send.children
      collection = type_of(receiver)
      mark_destructured_rows(node, collection)
      klass = instance_name(collection)
      return unless klass

      mark_group_key(node, nil, receiver) if klass == "::Hash"
      prefer_find(node, parent, name, klass)
      return unless statement?(node, parent) && VALUE_CLASSES.include?(klass)
      return if name.end_with?("!", "?") || ITERATORS.include?(name) || !bang?(klass, name)

      add(node, "UnusedResult", "`#{src(send)} { ... }` returns a new #{klass.delete_prefix("::")} and its result is not used; `#{name}!` changes the receiver")
    end

    # @rbs node: untyped
    # @rbs parent: untyped
    # @rbs name: Symbol
    # @rbs klass: String
    #: (untyped, untyped, Symbol, String) -> void
    def prefer_find(node, parent, name, klass)
      return unless parent&.type == :send && parent.children[0].equal?(node) && parent.children[1] == :first && parent.children.size == 2
      return unless %i[select filter].include?(name) && COLLECTIONS.include?(klass)

      add(parent, "PreferFind", "`#{name} { ... }.first` on #{klass.delete_prefix("::")} builds a whole list to take one; use `find { ... }`")
    end

    # @rbs node: untyped
    #: (untyped) -> void
    def assertion(node)
      inner = node.children[0]
      inner_type = raw_type(inner)
      asserted = raw_type(node)
      return unless inner_type && asserted

      # Steep types these from the assertion itself (a literal, an empty or
      # literal collection, nil, a generic `.new`), so the assertion is what
      # gave them their type: `false #: bool` widens what would be `false`.
      core = inner.type == :send && inner.children[1] == :freeze ? inner.children[0] : inner
      return if hint_shaped?(core) || inner_type.to_s.include?("bot")

      if inner_type == asserted && known?(asserted)
        add(node, "UnnecessaryTypeAssertion", "`#{src(inner)}` is already `#{asserted}`, so the `#:` assertion can go")
      elsif known?(inner_type) && members(inner_type).any? { nil_type?(_1) } && never_nil?(asserted)
        add(node, "NilDroppingAssertion",
            "`#{src(inner)}` is `#{inner_type}`; the assertion `#{asserted}` drops nil without a check. Raise or handle nil instead")
      end
    end

    # @rbs node: untyped
    #: (untyped) -> bool
    def hint_shaped?(node)
      return false unless node.is_a?(Parser::AST::Node)
      return true if %i[array hash nil true false int float str sym lambda block numblock].include?(node.type) || (node.type == :send && node.children[1] == :new)
      return node.children.drop(1).any? { hint_shaped?(_1) } if node.type == :if
      return node.children.any? { hint_shaped?(_1) } if %i[or and].include?(node.type)

      # Only value-producing branches take the assertion's hint. In a
      # rescue clause the exception list itself is an array, and must not
      # hide a redundant assertion on a pair of already typed results.
      case node.type
      when :begin, :kwbegin, :resbody
        return hint_shaped?(node.children.last)
      when :ensure
        return hint_shaped?(node.children.first)
      when :rescue
        body, *handlers, otherwise = node.children
        return hint_shaped?(otherwise || body) || handlers.any? { hint_shaped?(_1) }
      end

      false
    end

    # @rbs node: untyped
    #: (untyped) -> void
    def splat(node)
      value = node.children[0] or return
      type = type_of(value)
      return unless instance_name(type) == "::Hash"

      add(node, "MisusedSplat", "`#{src(value)}` is `#{type}`; `*` splits it into [key, value] pairs. Use `**` for keywords")
    end

    # --- method definitions ---

    # @rbs node: untyped
    # @rbs nesting: Array[String]
    # @rbs singleton: bool
    #: (untyped, Array[String], bool) -> void
    def def_rules(node, nesting, singleton)
      return if nesting.empty?

      name = node.type == :defs ? node.children[1] : node.children[0]
      type_name = "::#{nesting.join("::")}"
      definition = singleton ? singleton_definition(type_name) : instance_definition(type_name)
      returns = definition&.methods&.[](name)&.method_types&.map { _1.type.return_type } || []
      return if returns.empty?

      if name.end_with?("?") && returns.none? { boolish?(_1) }
        add(node.loc.name, "PredicateReturnType", "`#{name}` ends with `?` but returns `#{returns.join(" | ")}`; return bool or rename it")
      end
      body = node.children.last
      last = body&.type == :begin ? body.children.last : body
      return unless last&.type == :self && returns.all? { _1.is_a?(RBS::Types::ClassInstance) && _1.name.to_s == type_name }

      add(node.loc.name, "PreferReturnSelfType", "`#{name}` returns `self` but its type says `#{type_name.delete_prefix("::")}`; `-> self` keeps the subclass type")
    end

    # @rbs type: untyped
    #: (untyped) -> bool
    def boolish?(type)
      case type
      when RBS::Types::Bases::Bool, RBS::Types::Bases::Any, RBS::Types::Bases::Top then true
      when RBS::Types::Literal then [true, false].include?(type.literal)
      when RBS::Types::Alias then type.name.to_s.delete_prefix("::") == "boolish"
      when RBS::Types::Optional then boolish?(type.type)
      when RBS::Types::Union then type.types.all? { boolish?(_1) || _1.is_a?(RBS::Types::Bases::Nil) }
      else false
      end
    end

    # Steep finds these itself, but its default diagnostic levels hide them as hints.
    #: () -> void
    def steep_hidden
      @typing.errors.each do |error|
        case error
        when Steep::Diagnostic::Ruby::FalseAssertion
          # A trailing assertion may attach to the condition before `then`.
          # Show the expression Steep picked, even when its logic type has no Ruby name.
          inner = error.node.children.first
          add(error.location, "FalseAssertion",
              "Steep applies `#{error.assertion_type}` to `#{src(inner)}`, whose type is unrelated. Check the type and the placement of `#:`")
        when Steep::Diagnostic::Ruby::UnreachableBranch, Steep::Diagnostic::Ruby::UnreachableValueBranch
          next if @deciders[error.node]&.any? { reads_untrusted_type?(_1) }

          add(error.location, "UnreachableBranch", error.header_line)
        when Steep::Diagnostic::Ruby::DeprecatedReference
          add(error.location, "DeprecatedReference", error.header_line)
        end
      end
    end

    # Steep decides a branch is unreachable from the same types the rules
    # above distrust: `h[k].nil?` is never true to it. Such a branch is kept.
    # @rbs node: untyped
    #: (untyped) -> bool
    def reads_untrusted_type?(node)
      return false unless node.is_a?(Parser::AST::Node)
      return true if hidden_value?(node)

      node.children.any? { reads_untrusted_type?(_1) }
    end
  end
end
