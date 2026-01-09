import { useEffect, useRef, useState } from 'react';
import { gsap } from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';

gsap.registerPlugin(ScrollTrigger);

type ViewMode = 'functional' | 'imperative' | 'both';

interface Example {
  name: string;
  functional: string;
  imperative: string;
  description: string;
}

const examples: Example[] = [
  {
    name: 'Factorial',
    description: 'Calculate n! using recursion or iteration',
    functional: `bind abstraction factorial : Integer -> Integer of
    lambda n:
        if n <= 1 then 1
        else n * factorial(n - 1)`,
    imperative: `bind procedure factorial : Integer -> Integer of
    lambda n:
        bind mutable result : Integer = 1
        while n > 1:
            result = result * n
            n = n - 1
        return result`,
  },
  {
    name: 'Sum List',
    description: 'Sum all elements in a list',
    functional: `bind abstraction sum_list : [Integer] -> Integer of
    lambda xs:
        match xs:
            | [] -> 0
            | [head | tail] -> head + sum_list(tail)`,
    imperative: `bind procedure sum_list : [Integer] -> Integer of
    lambda xs:
        bind mutable total : Integer = 0
        for x in xs:
            total = total + x
        return total`,
  },
  {
    name: 'Fibonacci',
    description: 'Calculate the nth Fibonacci number',
    functional: `bind abstraction fib : Integer -> Integer of
    lambda n:
        if n <= 1 then n
        else fib(n - 1) + fib(n - 2)`,
    imperative: `bind procedure fib : Integer -> Integer of
    lambda n:
        bind mutable a : Integer = 0
        bind mutable b : Integer = 1
        while n > 0:
            (a, b) = (b, a + b)
            n = n - 1
        return a`,
  },
];

export default function ParadigmsSection() {
  const sectionRef = useRef<HTMLElement>(null);
  const headlineRef = useRef<HTMLDivElement>(null);
  const contentRef = useRef<HTMLDivElement>(null);
  
  const [viewMode, setViewMode] = useState<ViewMode>('both');
  const [currentExampleIndex, setCurrentExampleIndex] = useState(0);
  const [isAnimating, setIsAnimating] = useState(false);

  const currentExample = examples[currentExampleIndex];

  useEffect(() => {
    const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (prefersReducedMotion) return;

    const ctx = gsap.context(() => {
      gsap.fromTo(headlineRef.current,
        { opacity: 0, y: 50 },
        {
          scrollTrigger: {
            trigger: sectionRef.current,
            start: 'top 70%',
            toggleActions: 'play none none reverse',
          },
          opacity: 1,
          y: 0,
          duration: 1,
          ease: 'power3.out',
        }
      );

      gsap.fromTo(contentRef.current,
        { opacity: 0, y: 30 },
        {
          scrollTrigger: {
            trigger: contentRef.current,
            start: 'top 80%',
            toggleActions: 'play none none reverse',
          },
          opacity: 1,
          y: 0,
          duration: 0.8,
          delay: 0.2,
          ease: 'power3.out',
        }
      );
    }, sectionRef);

    return () => ctx.revert();
  }, []);

  const handleExampleChange = (index: number) => {
    if (isAnimating || index === currentExampleIndex) return;
    setIsAnimating(true);
    
    // Fade out, change, fade in
    setTimeout(() => {
      setCurrentExampleIndex(index);
      setIsAnimating(false);
    }, 150);
  };

  const CodeBlock = ({ 
    code, 
    label, 
    icon,
    isActive 
  }: { 
    code: string; 
    label: string; 
    icon: React.ReactNode;
    isActive: boolean;
  }) => (
    <div 
      className={`relative glass-card rounded-xl sm:rounded-2xl overflow-hidden transition-all duration-500 ${
        isActive ? 'ring-2 ring-accent/50 shadow-[0_0_30px_rgba(0,217,255,0.15)]' : ''
      }`}
    >
      {/* Header */}
      <div className="flex items-center justify-between px-4 sm:px-5 py-3 border-b border-white/10 bg-white/[0.02]">
        <div className="flex items-center gap-2 sm:gap-3">
          <div className="w-8 h-8 rounded-lg bg-accent/10 flex items-center justify-center">
            {icon}
          </div>
          <span className="text-sm sm:text-base font-semibold text-white">{label}</span>
        </div>
        <div className="flex items-center gap-1.5">
          <div className="w-2.5 h-2.5 rounded-full bg-red-500/70" />
          <div className="w-2.5 h-2.5 rounded-full bg-yellow-500/70" />
          <div className="w-2.5 h-2.5 rounded-full bg-green-500/70" />
        </div>
      </div>
      
      {/* Code */}
      <div className="p-4 sm:p-5 overflow-x-auto">
        <pre className="text-xs sm:text-sm font-mono text-text-light leading-relaxed whitespace-pre-wrap">
          {code.split('\n').map((line, i) => (
            <div key={i} className="flex">
              <span className="w-6 sm:w-8 text-text-light/30 select-none text-right pr-3 sm:pr-4 flex-shrink-0">
                {i + 1}
              </span>
              <span className="flex-1">{line}</span>
            </div>
          ))}
        </pre>
      </div>
    </div>
  );

  return (
    <section
      ref={sectionRef}
      className="min-h-screen flex flex-col items-center justify-center px-4 sm:px-6 py-16 sm:py-24 relative overflow-hidden"
    >
      {/* Background */}
      <div className="absolute inset-0 pointer-events-none">
        <div className="absolute top-1/4 left-1/4 w-64 sm:w-96 h-64 sm:h-96 bg-accent/5 rounded-full blur-3xl" />
        <div className="absolute bottom-1/4 right-1/4 w-48 sm:w-72 h-48 sm:h-72 bg-primary-light/20 rounded-full blur-3xl" />
        {/* Connection line visual */}
        <div className="absolute top-1/2 left-0 right-0 h-px bg-gradient-to-r from-transparent via-accent/10 to-transparent hidden lg:block" />
      </div>

      <div className="max-w-6xl mx-auto relative z-10 w-full">
        {/* Headline */}
        <div ref={headlineRef} className="text-center mb-10 sm:mb-16">
          <h2 className="font-bold text-white mb-4 leading-tight text-2xl sm:text-3xl md:text-4xl lg:text-5xl">
            <span className="text-accent text-glow">Functional</span>
            <span className="mx-2 sm:mx-4 text-accent/60">⇄</span>
            <span className="text-accent text-glow">Imperative</span>
          </h2>
          <p className="text-text-light/70 text-base sm:text-lg max-w-xl mx-auto">
            Two ways to solve the same problem. Choose your style.
          </p>
        </div>

        <div ref={contentRef}>
          {/* Controls Row */}
          <div className="flex flex-col sm:flex-row items-center justify-between gap-4 sm:gap-6 mb-6 sm:mb-8">
            {/* View Mode Switcher */}
            <div className="glass-card rounded-xl p-1.5 inline-flex">
              <button
                onClick={() => setViewMode('functional')}
                className={`px-4 sm:px-6 py-2.5 rounded-lg text-xs sm:text-sm font-semibold transition-all duration-300 ${
                  viewMode === 'functional'
                    ? 'bg-accent text-primary-dark shadow-lg'
                    : 'text-text-light/70 hover:text-white hover:bg-white/5'
                }`}
              >
                Functional
              </button>
              <button
                onClick={() => setViewMode('both')}
                className={`px-4 sm:px-6 py-2.5 rounded-lg text-xs sm:text-sm font-semibold transition-all duration-300 ${
                  viewMode === 'both'
                    ? 'bg-accent text-primary-dark shadow-lg'
                    : 'text-text-light/70 hover:text-white hover:bg-white/5'
                }`}
              >
                <span className="hidden sm:inline">Compare Both</span>
                <span className="sm:hidden">Both</span>
              </button>
              <button
                onClick={() => setViewMode('imperative')}
                className={`px-4 sm:px-6 py-2.5 rounded-lg text-xs sm:text-sm font-semibold transition-all duration-300 ${
                  viewMode === 'imperative'
                    ? 'bg-accent text-primary-dark shadow-lg'
                    : 'text-text-light/70 hover:text-white hover:bg-white/5'
                }`}
              >
                Imperative
              </button>
            </div>

            {/* Example Selector */}
            <div className="flex items-center gap-2">
              <span className="text-text-light/50 text-sm hidden sm:inline">Example:</span>
              <div className="flex gap-1.5">
                {examples.map((example, index) => (
                  <button
                    key={example.name}
                    onClick={() => handleExampleChange(index)}
                    className={`px-3 sm:px-4 py-2 rounded-lg text-xs sm:text-sm font-medium transition-all duration-300 ${
                      currentExampleIndex === index
                        ? 'glass-card text-accent border border-accent/30'
                        : 'text-text-light/60 hover:text-white hover:bg-white/5'
                    }`}
                  >
                    {example.name}
                  </button>
                ))}
              </div>
            </div>
          </div>

          {/* Example Description */}
          <div className="text-center mb-6">
            <p className="text-text-light/60 text-sm">
              {currentExample.description}
            </p>
          </div>

          {/* Code Display */}
          <div 
            className={`grid gap-4 sm:gap-6 transition-opacity duration-300 ${
              isAnimating ? 'opacity-50' : 'opacity-100'
            } ${
              viewMode === 'both' 
                ? 'grid-cols-1 lg:grid-cols-2' 
                : 'grid-cols-1 max-w-2xl mx-auto'
            }`}
          >
            {/* Functional Code */}
            {(viewMode === 'functional' || viewMode === 'both') && (
              <CodeBlock
                code={currentExample.functional}
                label="Functional Approach"
                isActive={viewMode === 'functional'}
                icon={
                  <svg className="w-4 h-4 text-accent" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M4 4v5h.582m15.356 2A8.001 8.001 0 004.582 9m0 0H9m11 11v-5h-.581m0 0a8.003 8.003 0 01-15.357-2m15.357 2H15" />
                  </svg>
                }
              />
            )}

            {/* Connection indicator for side-by-side */}
            {viewMode === 'both' && (
              <div className="hidden lg:flex absolute left-1/2 top-1/2 -translate-x-1/2 -translate-y-1/2 z-20">
                <div className="w-12 h-12 rounded-full glass-card flex items-center justify-center">
                  <span className="text-accent text-lg font-bold">=</span>
                </div>
              </div>
            )}

            {/* Imperative Code */}
            {(viewMode === 'imperative' || viewMode === 'both') && (
              <CodeBlock
                code={currentExample.imperative}
                label="Imperative Approach"
                isActive={viewMode === 'imperative'}
                icon={
                  <svg className="w-4 h-4 text-accent" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M4 6h16M4 10h16M4 14h16M4 18h16" />
                  </svg>
                }
              />
            )}
          </div>

          {/* Equivalence Message */}
          <div className="mt-8 sm:mt-12 text-center">
            <div className="inline-flex items-center gap-3 glass-card px-5 sm:px-6 py-3 rounded-full">
              <div className="flex -space-x-1">
                <div className="w-3 h-3 rounded-full bg-accent/80" />
                <div className="w-3 h-3 rounded-full bg-accent/60" />
                <div className="w-3 h-3 rounded-full bg-accent/40" />
              </div>
              <span className="text-text-light/80 text-sm sm:text-base">
                Same result, different expression — <span className="text-accent font-medium">you choose</span>
              </span>
            </div>
          </div>

          {/* Feature Pills */}
          <div className="mt-8 flex flex-wrap justify-center gap-3">
            <div className="glass-card px-4 py-2 rounded-lg">
              <span className="text-xs sm:text-sm text-text-light/70">
                <span className="text-accent">Functional:</span> Recursion • Immutability • Expressions
              </span>
            </div>
            <div className="glass-card px-4 py-2 rounded-lg">
              <span className="text-xs sm:text-sm text-text-light/70">
                <span className="text-accent">Imperative:</span> Loops • Mutation • Statements
              </span>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
