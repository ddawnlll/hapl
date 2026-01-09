import { useEffect, useRef } from 'react';
import { gsap } from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';

gsap.registerPlugin(ScrollTrigger);

export default function CTASection() {
  const sectionRef = useRef<HTMLElement>(null);
  const titleRef = useRef<HTMLHeadingElement>(null);
  const ctasRef = useRef<HTMLDivElement>(null);
  const footerRef = useRef<HTMLElement>(null);

  useEffect(() => {
    const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (prefersReducedMotion) return;

    const ctx = gsap.context(() => {
      gsap.fromTo(titleRef.current,
        { opacity: 0, scale: 0.9, y: 40 },
        {
          scrollTrigger: {
            trigger: sectionRef.current,
            start: 'top 70%',
            toggleActions: 'play none none reverse',
          },
          opacity: 1,
          scale: 1,
          y: 0,
          duration: 1,
          ease: 'power3.out',
        }
      );

      const buttons = ctasRef.current?.children;
      if (buttons && buttons.length > 0) {
        gsap.fromTo(buttons,
          { opacity: 0, y: 40 },
          {
            scrollTrigger: {
              trigger: ctasRef.current,
              start: 'top 80%',
              toggleActions: 'play none none reverse',
            },
            opacity: 1,
            y: 0,
            duration: 0.8,
            stagger: 0.15,
            ease: 'power2.out',
          }
        );
      }

      gsap.fromTo(footerRef.current,
        { opacity: 0, y: 20 },
        {
          scrollTrigger: {
            trigger: footerRef.current,
            start: 'top 90%',
            toggleActions: 'play none none reverse',
          },
          opacity: 1,
          y: 0,
          duration: 0.6,
          ease: 'power2.out',
        }
      );
    }, sectionRef);

    return () => ctx.revert();
  }, []);

  return (
    <section
      ref={sectionRef}
      className="min-h-screen flex flex-col items-center justify-center px-4 sm:px-6 py-16 sm:py-24 relative"
    >
      {/* Background effects */}
      <div className="absolute inset-0 overflow-hidden pointer-events-none">
        <div className="absolute top-1/2 left-1/2 -translate-x-1/2 -translate-y-1/2 w-[800px] h-[800px] rounded-full bg-accent/5 blur-3xl" />
        <div className="absolute bottom-0 left-0 right-0 h-px bg-gradient-to-r from-transparent via-accent/30 to-transparent" />
      </div>

      <div className="relative z-10 text-center max-w-3xl mx-auto px-2">
        {/* Title */}
        <h2
          ref={titleRef}
          className="font-bold text-white mb-4 sm:mb-6 leading-tight text-2xl sm:text-3xl md:text-4xl lg:text-5xl"
        >
          Start <span className="text-accent text-glow">Building</span>
        </h2>
        <p className="text-text-light/70 text-base sm:text-lg mb-8 sm:mb-12">
          Join developers building the future of programming.
        </p>

        {/* CTAs */}
        <div ref={ctasRef} className="flex flex-col sm:flex-row items-center justify-center gap-3 sm:gap-4 mb-12 sm:mb-20">
          <a
            href="#download"
            className="btn-primary group inline-flex items-center gap-2 sm:gap-3 text-base sm:text-lg w-full sm:w-auto justify-center"
          >
            Download HAPL
            <svg
              className="w-5 h-5 transition-transform duration-300 group-hover:translate-y-1"
              fill="none"
              stroke="currentColor"
              viewBox="0 0 24 24"
            >
              <path
                strokeLinecap="round"
                strokeLinejoin="round"
                strokeWidth={2}
                d="M4 16v1a3 3 0 003 3h10a3 3 0 003-3v-1m-4-4l-4 4m0 0l-4-4m4 4V4"
              />
            </svg>
          </a>
          <a
            href="#docs"
            className="btn-secondary inline-flex items-center gap-2 sm:gap-3 text-base sm:text-lg w-full sm:w-auto justify-center"
          >
            Read Documentation
            <svg
              className="w-5 h-5 transition-transform duration-300 group-hover:translate-x-1"
              fill="none"
              stroke="currentColor"
              viewBox="0 0 24 24"
            >
              <path
                strokeLinecap="round"
                strokeLinejoin="round"
                strokeWidth={2}
                d="M9 5l7 7-7 7"
              />
            </svg>
          </a>
        </div>

        {/* Stats/Social proof */}
        <div className="flex flex-wrap items-center justify-center gap-4 sm:gap-8 mb-8 sm:mb-12">
          <div className="glass-card px-4 sm:px-6 py-2 sm:py-3 rounded-lg sm:rounded-xl">
            <div className="text-xl sm:text-2xl font-bold text-accent">10k+</div>
            <div className="text-text-light/60 text-xs sm:text-sm">Downloads</div>
          </div>
          <div className="glass-card px-4 sm:px-6 py-2 sm:py-3 rounded-lg sm:rounded-xl">
            <div className="text-xl sm:text-2xl font-bold text-accent">MIT</div>
            <div className="text-text-light/60 text-xs sm:text-sm">License</div>
          </div>
          <div className="glass-card px-4 sm:px-6 py-2 sm:py-3 rounded-lg sm:rounded-xl">
            <div className="text-xl sm:text-2xl font-bold text-accent">v1.0</div>
            <div className="text-text-light/60 text-xs sm:text-sm">Stable Release</div>
          </div>
        </div>
      </div>

      {/* Footer */}
      <footer
        ref={footerRef}
        className="absolute bottom-0 left-0 right-0 py-6 sm:py-8 glass-dark"
      >
        <div className="max-w-6xl mx-auto px-4 sm:px-6 flex flex-col sm:flex-row items-center justify-between gap-4">
          <div className="text-text-light/50 text-xs sm:text-sm text-center sm:text-left">
            © 2024 HAPL. Open source under MIT License.
          </div>
          <nav className="flex items-center gap-4 sm:gap-8">
            <a
              href="https://github.com"
              target="_blank"
              rel="noopener noreferrer"
              className="link-underline text-text-light/60 hover:text-accent transition-colors text-sm"
            >
              GitHub
            </a>
            <a
              href="#docs"
              className="link-underline text-text-light/60 hover:text-accent transition-colors text-sm"
            >
              Docs
            </a>
            <a
              href="#community"
              className="link-underline text-text-light/60 hover:text-accent transition-colors text-sm"
            >
              Community
            </a>
          </nav>
        </div>
      </footer>
    </section>
  );
}
