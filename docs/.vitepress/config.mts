
import { defineConfig } from 'vitepress'

export default defineConfig({
  title: "HOLY-APL",
  description: "ffdafkjafkdjsfkajfdkasjfasdfakkfadfafdadfasdfasdfasdfasdfasdfadsfadfadsfadsfasdfaHoly abstractive programming language",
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
        text: 'Getting Started',
        collapsed: false,
        items: [
          { text: 'What is HOLY-APL?', link: '/guide/what-is-holy-apl' },
          { text: 'Why Abstractive Programming?', link: '/guide/why-abstractive' },
          { text: 'Pros & Cons', link: '/guide/pros-cons' },
          { text: 'Installation & Setup', link: '/guide/installation' }
        ]
      },
      {
        text: 'Basics',
        collapsed: false,
        items: [
          { text: 'Core Concepts', link: '/basics/core-concepts' },
          { text: 'Data Types', link: '/basics/data-types' },
          { text: 'Comments & Literals', link: '/basics/comments-literals' },
          { text: 'Hello World', link: '/basics/hello-world' }
        ]
      },
      {
        text: 'Functions',
        collapsed: false,
        items: [
          { text: 'Function Definition', link: '/functions/definition' },
          { text: 'Lambda Functions', link: '/functions/lambda' },
          { text: 'Function Parameters', link: '/functions/parameters' },
          { text: 'Return Types', link: '/functions/return-types' }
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
          { text: 'Arrays, Lists & Vectors', link: '/variables/collections' }
        ]
      },
      {
        text: 'Operators',
        collapsed: false,
        items: [
          { text: 'Pipe Operator (|>)', link: '/operators/pipe' },
          { text: 'Transformation Operator (|->)', link: '/operators/transformation' },
          { text: 'Enhancement Operator (|>>)', link: '/operators/enhancement' },
          { text: 'Bidirectional Operator (<->)', link: '/operators/bidirectional' },
          { text: 'Arithmetic Operators', link: '/operators/arithmetic' },
          { text: 'Comparison Operators', link: '/operators/comparison' },
          { text: 'Logical Operators', link: '/operators/logical' },
          { text: 'Operator Precedence', link: '/operators/precedence' }
        ]
      },
      {
        text: 'Type System',
        collapsed: false,
        items: [
          { text: 'Abstraction Definitions', link: '/types/definitions' },
          { text: 'Abstraction Categories', link: '/types/categories' },
          { text: 'Type Constraints', link: '/types/constraints' },
          { text: 'Which and With Keywords', link: '/types/which-with' },
          { text: 'Type Implementations', link: '/types/implementations' },
          { text: 'Type Inference', link: '/types/inference' }
        ]
      },
      {
        text: 'Casting & Transformation',
        collapsed: false,
        items: [
          { text: 'Basic Casting', link: '/casting/basic' },
          { text: 'Enhancement Casting', link: '/casting/enhancement' },
          { text: 'Bidirectional Casting', link: '/casting/bidirectional' },
          { text: 'Arrow Syntax', link: '/casting/arrow-syntax' },
          { text: 'Round-trip Safety', link: '/casting/round-trip' },
          { text: 'Transformation Chains', link: '/casting/chains' }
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
          { text: 'Guards', link: '/conditionals/guards' },
          { text: 'Exhaustiveness Checking', link: '/conditionals/exhaustiveness' }
        ]
      },
      {
        text: 'Repetitive Operations',
        collapsed: false,
        items: [
          { text: 'Recursion', link: '/loops/recursion' },
          { text: 'Loops', link: '/loops/loops' },
          { text: 'Iteration Patterns', link: '/loops/iteration' },
          { text: 'Tail Call Optimization', link: '/loops/tail-call' }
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
          { text: 'Metaprogramming', link: '/advanced/metaprogramming' }
        ]
      },
      {
        text: 'Reference',
        collapsed: true,
        items: [
          { text: 'Syntax Grammar', link: '/reference/syntax-grammar' },
          { text: 'Keyword Reference', link: '/reference/keywords' },
          { text: 'Operator Reference', link: '/reference/operators' },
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
          { text: 'AI Prompts', link: '/future/ai-prompts' }
        ]
      }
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


