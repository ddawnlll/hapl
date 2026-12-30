
import { readFileSync } from 'fs'
import { fileURLToPath } from 'url'
import { dirname, join } from 'path'

const __dirname = dirname(fileURLToPath(import.meta.url))

import { defineConfig } from 'vitepress'

const haplGrammar = JSON.parse(
  readFileSync(join(__dirname, 'hapl.tmLanguage.json'), 'utf8')
)

const ebnfGrammar = JSON.parse(
  readFileSync(join(__dirname, 'ebnf.tmLanguage.json'), 'utf8')
)


export default defineConfig({
  title: "HOLY-APL",
  description: "abstractive programming language",
  base: '/',
  markdown: {
    languages: [
      {
        name: 'hapl',
        scopeName: 'source.hapl',
        aliases: ['holy-apl', 'hapl-t'],
        // Spread only the necessary grammar properties
        patterns: haplGrammar.patterns,
        repository: haplGrammar.repository
      },
      {
        name: 'ebnf',
        scopeName: 'source.ebnf',
        aliases: ['bnf'],
        patterns: ebnfGrammar.patterns,
        repository: ebnfGrammar.repository
      }
    ]
  },
  themeConfig: {
    logo: '/logo.svg',
    
    nav: [
      { text: 'Home', link: '/' },
      { text: 'Guide', link: '/guide/getting-started' },
      { text: 'Reference', link: '/reference/syntax-grammar' },
      { text: 'Examples', link: '/examples/core-examples' }
    ],

    sidebar: [
      {
        text: 'AI Prompt',
        collapsed: false,
        items: [
          { text: 'General HAPL Prompt', link: '/prompt' }
        ]
      },
      {
        text: 'Getting Started',
        collapsed: false,
        items: [
          { text: 'What is HOLY-APL?', link: '/guide/what-is-holy-apl' },
          { text: 'Why Abstractive Programming?', link: '/guide/why-abstractive' },
          { text: 'Installation & Setup', link: '/guide/installation' }
        ]
      },
      {
        text: 'Basics',
        collapsed: false,
        items: [
          { text: 'Hello World', link: '/basics/hello-world' },
          { text: 'Core Concepts', link: '/basics/core-concepts' },
          { text: 'Data Types', link: '/basics/data-types' },
          { text: 'Comments & Literals', link: '/basics/comments-literals' },
          { text: 'AI Prompt', link: '/basics/prompt' },
        ]
      },
      {
        text: 'Functions',
        collapsed: false,
        items: [
          { text: 'Function Definition', link: '/functions/definition' },
          { text: 'AI Prompt', link: '/functions/prompt' },
        ]
      },
      {
        text: 'Modules & Imports',
        collapsed: false,
        items: [
          { text: 'Importing Libraries', link: '/modules/importing' },
          { text: 'Module Examples', link: '/examples/modules' }, // Move from Examples section
          { text: 'AI Prompt', link: '/modules/prompt' },
        ]
      },
      {
        text: 'Variables & Mutation',
        collapsed: false,
        items: [
          { text: 'Variable Declaration', link: '/variables/declaration' },
          { text: 'Mutable Abstractions', link: '/variables/mutable' },
          { text: 'Constants', link: '/variables/constants' },
          { text: 'Binding', link: '/variables/binding' },
          { text: 'Arrays, Lists & Vectors', link: '/variables/collections' },
          { text: 'AI Prompt', link: '/variables/prompt' }
        ]
      },
      {
        text: 'Operators',
        collapsed: false,
        items: [
          { text: 'Application Operators (Pipe Operators) ', link: '/operators/pipe' },
          { text: 'Transformation Operator ', link: '/operators/transformation' },
          { text: 'Bidirectional Operator (<->)', link: '/operators/bidirectional' },
          { text: 'Arithmetic Operators', link: '/operators/arithmetic' },
          { text: 'Comparison Operators', link: '/operators/comparison' },
          { text: 'Logical Operators', link: '/operators/logical' },
          { text: 'Operator Precedence', link: '/operators/precedence' },
          { text: 'AI Prompt', link: '/operators/prompt' }
        ]
      },
      {
        text: 'Type System',
        collapsed: false,
        items: [
          { text: 'Abstraction Definitions', link: '/types/definitions' },
          { text: 'Contracts (requires/ensures)', link: '/types/contracts' },
          { text: 'Type Constraints', link: '/types/constraints' },
          { text: 'Which and With Keywords', link: '/types/which-with' },
          { text: 'Type Implementations', link: '/types/implementations' },
          { text: 'Type Inference', link: '/types/inference' },
          { text: 'AI Prompt', link: '/types/prompt' }
        ]
      },
      {
        text: 'Casting & Transformation',
        collapsed: false,
        items: [
          { text: 'Basic Casting', link: '/casting/basic' },
          { text: 'Bidirectional Casting', link: '/casting/bidirectional' },
          { text: 'Round-trip Safety', link: '/casting/round-trip' },
          { text: 'AI Prompt', link: '/casting/prompt' },
        ]
      },
      {
        text: 'Data Manipulation',
        collapsed: false,
        items: [
          { text: 'Collections', link: '/data/collections' },
          { text: 'Transformations', link: '/data/transformations' },
          { text: 'Composition Patterns', link: '/data/composition' },
          { text: 'Pipeline Patterns', link: '/data/pipeline' },
          { text: 'Transduce Operations', link: '/data/transduce' }
        ]
      },
      {
        text: 'Conditionals',
        collapsed: false,
        items: [
          { text: 'If/Else Expressions', link: '/conditionals/if-else' },
          { text: 'Pattern Matching', link: '/conditionals/pattern-matching' },
          { text: 'Error Handling', link: '/conditionals/error-handling' },
          { text: 'AI Prompt', link: '/conditionals/prompt' }
        ]
      },
      {
        text: 'Repetitive Operations',
        collapsed: false,
        items: [
          { text: 'Recursion', link: '/loops/recursion' },
          { text: 'Loops', link: '/loops/loops' },
          { text: 'Iteration Patterns', link: '/loops/iteration' },
          { text: 'Tail Call Optimization', link: '/loops/tail-call' },
          { text: 'AI Prompt', link: '/loops/prompt' }
        ]
      },
      {
        text: 'Advanced Topics',
        collapsed: true,
        items: [
          { text: 'Monoids', link: '/advanced/monoids' },
          { text: 'Property Binding', link: '/advanced/property-binding' },
          { text: 'Auto-Binding Accessors', link: '/advanced/auto-binding' },
          { text: 'Composition & Bijections', link: '/advanced/composition' },
          { text: 'Inline Assembly', link: '/advanced/inline-assembly' },
          { text: 'Metaprogramming', link: '/advanced/metaprogramming' },
          { text: 'AI Prompt', link: '/advanced/prompt' }
        ]
      },
      {
        text: 'Reference',
        collapsed: true,
        items: [
          { text: 'Syntax Grammar', link: '/reference/syntax-grammar' },
          { text: 'Keyword Reference', link: '/reference/keywords' },
          { text: 'Operator Reference', link: '/reference/operators' },
          { text: 'Types Reference', link: '/reference/types' },
          { text: 'Contracts Reference', link: '/types/contracts' },
          { text: 'Operator Precedence Table', link: '/reference/precedence-table' },
          { text: 'Standard Library', link: '/reference/stdlib' },
          { text: 'Built-in Abstractions', link: '/reference/built-ins' }
        ]
      },
      {
        text: 'Theory',
        collapsed: true,
        items: [
          { text: 'Abstractive Programming Paradigm', link: '/theory/paradigm' },
          { text: 'Semantic Integrity', link: '/theory/semantic-integrity' },
          { text: 'Type System Foundations', link: '/theory/type-foundations' },
          { text: 'Category Theory', link: '/theory/category-theory' },
          { text: 'Abstraction Levels', link: '/theory/abstraction-levels' }
        ]
      },
      {
        text: 'Possible Extensions',
        collapsed: true,
        items: [
          { text: 'Meta Abstractions', link: '/extensions/meta-abstractions' },
          { text: 'Algebraic Type Systems', link: '/extensions/algebraic-types' },
          { text: 'Formal Verification', link: '/extensions/formal-verification' },
          { text: 'Advanced Implementations', link: '/extensions/advanced-impl' }
        ]
      },
      {
        text: 'Examples & Tutorials',
        collapsed: true,
        items: [
          { text: 'Core Examples', link: '/examples/core-examples' },
          { text: 'Temperature Conversion', link: '/examples/temperature' },
          { text: 'Heap Operations', link: '/examples/heap' },
          { text: 'Module Importing', link: '/examples/modules' },
          { text: 'Type Inference', link: '/examples/type-inference' },
          { text: 'TypeScript Interop', link: '/examples/typescript-interop' }
        ]
      },
      {
        text: 'Future Directions',
        collapsed: true,
        items: [
          { text: 'Roadmap', link: '/future/roadmap' },
          { text: 'Community Contributions', link: '/future/community' },
          { text: 'Ecosystem Development', link: '/future/ecosystem' },
          { text: 'AI Prompts', link: '/future/ai-prompts' },
          { text: 'AI Prompt', link: '/future/prompt' }
        ]
      }
          {
        text: 'Kernel Development',
        collapsed: false,
        items: [
          { text: 'Kernel Development', link: '/kernel' }
        ]
      },
],

    socialLinks: [
      { icon: 'github', link: 'https://github.com/yourusername/holy-apl' }
    ],

    search: {
      provider: 'local'
    },

    footer: {
      message: 'Released under the MIT License.',
      copyright: 'Copyright © 2024-present HOLY-APL Contributors'
    }
  }
})


