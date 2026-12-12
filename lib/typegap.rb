# frozen_string_literal: true
# rbs_inline: enabled

require "json"
require "optparse"
require "steep"
require_relative "typegap/version"
require_relative "typegap/finding"
require_relative "typegap/rules"
require_relative "typegap/type_facts"
require_relative "typegap/project"
require_relative "typegap/source_check"
require_relative "typegap/signature_check"
require_relative "typegap/cli"

# typegap reports where a Ruby project's RBS types and its code disagree, on
# the typing Steep infers. It ports the type-aware rules of typescript-eslint.
module Typegap
  # Every finding in a project, sorted by place. Paths select Ruby files
  # or directories. Signature files are read only when no path is given.
  #
  # @rbs root: String
  # @rbs paths: Array[String]
  # @rbs rules: Array[String]
  #: (root: String, ?paths: Array[String], ?rules: Array[String]) -> Array[Finding]
  def self.run(root:, paths: [], rules: Rules.select(only: nil, except: []))
    project = Project.new(root)
    found = [] #: Array[Finding]
    project.each_typing(paths) do |path, typing, builder|
      found.concat(SourceCheck.new(path, typing, builder, rules).findings)
    end
    if paths.empty?
      texts = project.own_signature_paths.to_h { [_1, File.read(File.join(project.root, _1))] }
      declared = texts.values.flat_map { SignatureCheck.declared_names(_1) }
      texts.each do |path, text|
        found.concat(SignatureCheck.new(path, text, rules, declared: declared).findings)
      end
    end
    found.sort_by(&:sort_key)
  end
end
