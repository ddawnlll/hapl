import { useEffect, useRef } from 'react';
import { gsap } from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';

gsap.registerPlugin(ScrollTrigger);

export default function EnsureSection() {
  const sectionRef = useRef<HTMLElement>(null);
  const headlineRef = useRef<HTMLDivElement>(null);
  const codeBlockRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (prefersReducedMotion) return;

    const ctx = gsap.context(() => {
      gsap.fromTo(headlineRef.current,
        { opacity: 0, x: -60 },
        {
          scrollTrigger: {
            trigger: sectionRef.current,
            start: 'top 70%',
            toggleActions: 'play none none reverse',
          },
          opacity: 1,
          x: 0,
          duration: 1,
          ease: 'power3.out',
        }
      );

      gsap.fromTo(codeBlockRef.current,
        { opacity: 0, x: 60 },
        {
          scrollTrigger: {
            trigger: sectionRef.current,
            start: 'top 70%',
            toggleActions: 'play none none reverse',
          },
          opacity: 1,
          x: 0,
          duration: 1,
          delay: 0.2,
          ease: 'power3.out',
        }
      );
    }, sectionRef);

    return () => ctx.revert();
  }, []);

  const codeLines = [
    { text: 'bind abstraction divide : (Float, Float) -> Float of', highlight: false },
    { text: '    requires lambda (a, b): b != 0.0', highlight: true },
    { text: '    ensures lambda result: result >= 0.0', highlight: true },
    { text: '    lambda (a, b): a / b', highlight: false },
  ];

  return (
    <section
      ref={sectionRef}
      className="min-h-screen flex items-center px-4 sm:px-6 py-16 sm:py-24 relative"
    >
      {/* Background elements */}
      <div className="absolute left-0 top-1/2 -translate-y-1/2 w-64 h-64 bg-accent/5 rounded-full blur-3xl pointer-events-none" />
      <div className="absolute right-0 top-1/3 w-48 h-48 bg-primary-light/20 rounded-full blur-3xl pointer-events-none" />

      <div className="max-w-6xl mx-auto grid grid-cols-1 lg:grid-cols-2 gap-8 lg:gap-20 items-center relative z-10">
        {/* Left: Headline */}
        <div ref={headlineRef}>
          <h2
            className="font-bold text-white mb-4 sm:mb-6 leading-tight text-2xl sm:text-3xl md:text-4xl lg:text-5xl"
          >
            Catch errors{' '}
            <span className="text-accent text-glow">before they happen</span>
          </h2>
          <p className="text-text-light/70 text-base sm:text-lg mb-6 sm:mb-8">
            Contracts define expectations. HAPL enforces them.
          </p>
          <div className="flex flex-wrap gap-3 sm:gap-4">
            <div className="glass-card px-3 sm:px-4 py-2 rounded-lg text-xs sm:text-sm text-text-light/80">
              <span className="text-accent font-semibold">requires</span> — preconditions
            </div>
            <div className="glass-card px-3 sm:px-4 py-2 rounded-lg text-xs sm:text-sm text-text-light/80">
              <span className="text-accent font-semibold">ensures</span> — postconditions
            </div>
          </div>
        </div>

        {/* Right: Code Block */}
        <div
          ref={codeBlockRef}
          className="relative glass-card rounded-xl sm:rounded-2xl overflow-hidden group hover:shadow-[0_0_50px_rgba(0,217,255,0.15)] transition-shadow duration-500"
        >
          {/* Code header */}
          <div className="flex items-center gap-2 px-4 sm:px-6 py-3 sm:py-4 border-b border-white/10">
            <div className="w-2.5 h-2.5 sm:w-3 sm:h-3 rounded-full bg-red-500/80" />
            <div className="w-2.5 h-2.5 sm:w-3 sm:h-3 rounded-full bg-yellow-500/80" />
            <div className="w-2.5 h-2.5 sm:w-3 sm:h-3 rounded-full bg-green-500/80" />
            <span className="ml-2 sm:ml-4 text-text-light/40 text-xs sm:text-sm font-mono">divide.hapl</span>
          </div>
          
          <pre className="p-4 sm:p-6 overflow-x-auto text-xs sm:text-sm md:text-base font-mono">
            {codeLines.map((line, i) => (
              <div
                key={i}
                className={`py-1 transition-all duration-300 ${
                  line.highlight
                    ? 'bg-accent/10 border-l-2 border-accent -ml-6 pl-6 text-accent hover:bg-accent/20'
                    : 'text-text-light hover:text-white'
                }`}
              >
                {line.text}
              </div>
            ))}
          </pre>

          {/* Check icon - animated on hover */}
          <div className="absolute -top-2 -right-2 w-12 h-12 bg-gradient-to-br from-accent to-accent/80 rounded-full flex items-center justify-center shadow-lg shadow-accent/40 transition-transform duration-300 group-hover:scale-110 group-hover:rotate-12">
            <svg className="w-6 h-6 text-primary-dark" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={3} d="M5 13l4 4L19 7" />
            </svg>
          </div>
        </div>
      </div>
    </section>
  );
}
