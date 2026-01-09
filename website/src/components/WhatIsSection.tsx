import { useEffect, useRef } from 'react';
import { gsap } from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';

gsap.registerPlugin(ScrollTrigger);

export default function WhatIsSection() {
  const sectionRef = useRef<HTMLElement>(null);
  const headlineRef = useRef<HTMLHeadingElement>(null);
  const diagramRef = useRef<HTMLDivElement>(null);
  const principlesRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (prefersReducedMotion) return;

    const ctx = gsap.context(() => {
      gsap.fromTo(headlineRef.current, 
        { opacity: 0, y: 60 },
        {
          scrollTrigger: {
            trigger: sectionRef.current,
            start: 'top 80%',
            toggleActions: 'play none none reverse',
          },
          opacity: 1,
          y: 0,
          duration: 1,
          ease: 'power3.out',
        }
      );

      gsap.fromTo(
        diagramRef.current?.children || [],
        { opacity: 0, y: 40, scale: 0.9 },
        {
          scrollTrigger: {
            trigger: diagramRef.current,
            start: 'top 70%',
            toggleActions: 'play none none reverse',
          },
          opacity: 1,
          y: 0,
          scale: 1,
          duration: 0.8,
          stagger: 0.15,
          ease: 'power2.out',
        }
      );

      gsap.fromTo(
        principlesRef.current?.children || [],
        { opacity: 0, y: 30 },
        {
          scrollTrigger: {
            trigger: principlesRef.current,
            start: 'top 80%',
            toggleActions: 'play none none reverse',
          },
          opacity: 1,
          y: 0,
          duration: 0.6,
          stagger: 0.1,
          ease: 'power2.out',
        }
      );
    }, sectionRef);

    return () => ctx.revert();
  }, []);

  const DiagramCard = ({ icon, label }: { icon: React.ReactNode; label: string }) => (
    <div className="flex flex-col items-center group">
      <div className="glass-card glass-card-hover w-20 h-20 sm:w-28 sm:h-28 rounded-xl sm:rounded-2xl flex items-center justify-center mb-2 sm:mb-4 cursor-pointer">
        <div className="transition-transform duration-300 group-hover:scale-110">
          {icon}
        </div>
      </div>
      <span className="text-text-light/70 text-xs sm:text-sm font-medium group-hover:text-accent transition-colors duration-300">
        {label}
      </span>
    </div>
  );

  const Arrow = () => (
    <div className="flex items-center justify-center p-1 sm:p-2">
      <svg className="w-6 h-6 sm:w-8 sm:h-8 text-accent/60 rotate-90 md:rotate-0 transition-colors duration-300 hover:text-accent" fill="none" stroke="currentColor" viewBox="0 0 24 24">
        <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M17 8l4 4m0 0l-4 4m4-4H3" />
      </svg>
    </div>
  );

  return (
    <section
      ref={sectionRef}
      id="what-is-hapl"
      className="min-h-screen flex flex-col items-center justify-center px-4 sm:px-6 py-16 sm:py-24 relative"
    >
      {/* Background glow */}
      <div className="absolute top-1/2 left-1/2 -translate-x-1/2 -translate-y-1/2 w-[300px] sm:w-[500px] h-[300px] sm:h-[500px] bg-accent/5 rounded-full blur-3xl pointer-events-none" />

      <div className="max-w-5xl mx-auto text-center relative z-10">
        {/* Headline */}
        <h2
          ref={headlineRef}
          className="font-bold text-white mb-12 sm:mb-20 leading-tight text-2xl sm:text-3xl md:text-4xl lg:text-5xl px-2"
        >
          Programming where{' '}
          <span className="text-accent text-glow">syntax meets semantics</span>
        </h2>

        {/* Animated Diagram */}
        <div
          ref={diagramRef}
          className="flex flex-col md:flex-row items-center justify-center gap-4 sm:gap-6 md:gap-8 mb-12 sm:mb-20"
        >
          <DiagramCard 
            icon={
              <svg className="w-12 h-12 text-accent" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={1.5} d="M10 20l4-16m4 4l4 4-4 4M6 16l-4-4 4-4" />
              </svg>
            }
            label="Code"
          />

          <Arrow />

          <DiagramCard 
            icon={
              <svg className="w-12 h-12 text-accent" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={1.5} d="M9.663 17h4.673M12 3v1m6.364 1.636l-.707.707M21 12h-1M4 12H3m3.343-5.657l-.707-.707m2.828 9.9a5 5 0 117.072 0l-.548.547A3.374 3.374 0 0014 18.469V19a2 2 0 11-4 0v-.531c0-.895-.356-1.754-.988-2.386l-.548-.547z" />
              </svg>
            }
            label="Meaning"
          />

          <Arrow />

          <DiagramCard 
            icon={
              <svg className="w-12 h-12 text-accent" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={1.5} d="M14.752 11.168l-3.197-2.132A1 1 0 0010 9.87v4.263a1 1 0 001.555.832l3.197-2.132a1 1 0 000-1.664z" />
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={1.5} d="M21 12a9 9 0 11-18 0 9 9 0 0118 0z" />
              </svg>
            }
            label="Execution"
          />
        </div>

        {/* Three Principles */}
        <div
          ref={principlesRef}
          className="flex flex-col md:flex-row items-center justify-center gap-3 sm:gap-4 md:gap-4"
        >
          <div className="glass-card glass-card-hover px-4 sm:px-6 py-3 sm:py-4 rounded-lg sm:rounded-xl cursor-pointer">
            <span className="text-accent font-semibold text-base sm:text-lg">Design by Contract</span>
          </div>
          <div className="hidden md:block w-2 h-2 rounded-full bg-accent/50" />
          <div className="glass-card glass-card-hover px-4 sm:px-6 py-3 sm:py-4 rounded-lg sm:rounded-xl cursor-pointer">
            <span className="text-accent font-semibold text-base sm:text-lg">Explicit Data Flow</span>
          </div>
          <div className="hidden md:block w-2 h-2 rounded-full bg-accent/50" />
          <div className="glass-card glass-card-hover px-4 sm:px-6 py-3 sm:py-4 rounded-lg sm:rounded-xl cursor-pointer">
            <span className="text-accent font-semibold text-base sm:text-lg">True Flexibility</span>
          </div>
        </div>
      </div>
    </section>
  );
}
