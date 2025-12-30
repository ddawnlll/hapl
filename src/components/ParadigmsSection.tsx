import { useEffect, useRef, useState } from 'react';
import { gsap } from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';

gsap.registerPlugin(ScrollTrigger);

export default function ParadigmsSection() {
  const sectionRef = useRef<HTMLElement>(null);
  const headlineRef = useRef<HTMLHeadingElement>(null);
  const [activeParadigm, setActiveParadigm] = useState<'functional' | 'imperative'>('functional');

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
    }, sectionRef);

    return () => ctx.revert();
  }, []);

  const functionalCode = `bind abstraction factorial : Integer -> Integer of
    lambda n:
        if n <= 1 then 1
        else n * factorial(n - 1)`;

  const imperativeCode = `bind procedure factorial : Integer -> Integer of
    lambda n:
        bind mutable result : Integer = 1
        while n > 1:
            result = result * n
            n = n - 1
        return result`;

  return (
    <section
      ref={sectionRef}
      className="min-h-screen flex flex-col items-center justify-center px-4 sm:px-6 py-16 sm:py-24 relative"
    >
      {/* Background */}
      <div className="absolute inset-0 pointer-events-none">
        <div className="absolute top-1/4 left-1/4 w-64 h-64 bg-accent/5 rounded-full blur-3xl" />
        <div className="absolute bottom-1/4 right-1/4 w-48 h-48 bg-primary-light/20 rounded-full blur-3xl" />
      </div>

      <div className="max-w-5xl mx-auto relative z-10 w-full">
        {/* Headline */}
        <div ref={headlineRef} className="text-center mb-8 sm:mb-12">
          <h2
            className="font-bold text-white mb-3 sm:mb-4 leading-tight text-xl sm:text-2xl md:text-3xl lg:text-4xl"
          >
            <span className="text-accent text-glow">Functional</span> ⇋ <span className="text-accent text-glow">Imperative</span>
          </h2>
          <p className="text-text-light/70 text-base sm:text-lg">
            Your choice. Every time.
          </p>
        </div>

        {/* Toggle */}
        <div className="flex justify-center mb-6 sm:mb-10">
          <div className="glass-card inline-flex rounded-lg sm:rounded-xl p-1 sm:p-1.5">
            <button
              onClick={() => setActiveParadigm('functional')}
              className={`px-4 sm:px-8 py-2 sm:py-3 rounded-md sm:rounded-lg text-xs sm:text-sm font-semibold transition-all duration-300 ${
                activeParadigm === 'functional'
                  ? 'bg-accent text-primary-dark shadow-lg shadow-accent/30'
                  : 'text-text-light/70 hover:text-white hover:bg-white/5'
              }`}
            >
              Functional
            </button>
            <button
              onClick={() => setActiveParadigm('imperative')}
              className={`px-4 sm:px-8 py-2 sm:py-3 rounded-md sm:rounded-lg text-xs sm:text-sm font-semibold transition-all duration-300 ${
                activeParadigm === 'imperative'
                  ? 'bg-accent text-primary-dark shadow-lg shadow-accent/30'
                  : 'text-text-light/70 hover:text-white hover:bg-white/5'
              }`}
            >
              Imperative
            </button>
          </div>
        </div>

        {/* Code Comparison */}
        <div className="grid grid-cols-1 lg:grid-cols-2 gap-4 sm:gap-6">
          {/* Functional */}
          <div
            onClick={() => setActiveParadigm('functional')}
            className={`relative glass-card rounded-xl sm:rounded-2xl overflow-hidden cursor-pointer transition-all duration-500 ${
              activeParadigm === 'functional'
                ? 'ring-2 ring-accent shadow-[0_0_40px_rgba(0,217,255,0.2)]'
                : 'opacity-60 hover:opacity-80'
            }`}
          >
            <div className="flex items-center justify-between px-4 sm:px-5 py-2 sm:py-3 border-b border-white/10">
              <div className="flex items-center gap-2">
                <div className="w-2 h-2 sm:w-2.5 sm:h-2.5 rounded-full bg-accent/80" />
                <span className="text-xs font-medium text-text-light/60 uppercase tracking-wider">Functional</span>
              </div>
              {activeParadigm === 'functional' && (
                <span className="text-xs text-accent font-semibold">Active</span>
              )}
            </div>
            <pre className="p-4 sm:p-5 overflow-x-auto text-xs sm:text-sm font-mono text-text-light leading-relaxed text-left whitespace-pre-wrap">
{functionalCode}
            </pre>
          </div>

          {/* Imperative */}
          <div
            onClick={() => setActiveParadigm('imperative')}
            className={`relative glass-card rounded-xl sm:rounded-2xl overflow-hidden cursor-pointer transition-all duration-500 ${
              activeParadigm === 'imperative'
                ? 'ring-2 ring-accent shadow-[0_0_40px_rgba(0,217,255,0.2)]'
                : 'opacity-60 hover:opacity-80'
            }`}
          >
            <div className="flex items-center justify-between px-4 sm:px-5 py-2 sm:py-3 border-b border-white/10">
              <div className="flex items-center gap-2">
                <div className="w-2 h-2 sm:w-2.5 sm:h-2.5 rounded-full bg-accent/80" />
                <span className="text-xs font-medium text-text-light/60 uppercase tracking-wider">Imperative</span>
              </div>
              {activeParadigm === 'imperative' && (
                <span className="text-xs text-accent font-semibold">Active</span>
              )}
            </div>
            <pre className="p-4 sm:p-5 overflow-x-auto text-xs sm:text-sm font-mono text-text-light leading-relaxed text-left whitespace-pre-wrap">
{imperativeCode}
            </pre>
          </div>
        </div>
      </div>
    </section>
  );
}
