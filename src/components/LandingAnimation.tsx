import { useEffect, useRef, useState, useCallback } from 'react';
import { gsap } from 'gsap';

interface LandingAnimationProps {
  onComplete: () => void;
}

export default function LandingAnimation({ onComplete }: LandingAnimationProps) {
  const containerRef = useRef<HTMLDivElement>(null);
  const lettersRef = useRef<(HTMLSpanElement | null)[]>([]);
  const fullTitleRef = useRef<HTMLDivElement>(null);
  const taglineRef = useRef<HTMLParagraphElement>(null);
  const [phase, setPhase] = useState<'letters' | 'title' | 'done'>('letters');
  const timelineRef = useRef<gsap.core.Timeline | null>(null);

  const handleComplete = useCallback(() => {
    setPhase('done');
    // Small delay to let fade out happen
    setTimeout(() => {
      onComplete();
    }, 400);
  }, [onComplete]);

  const handleSkip = useCallback(() => {
    if (timelineRef.current) {
      timelineRef.current.kill();
    }
    handleComplete();
  }, [handleComplete]);

  useEffect(() => {
    // Check for reduced motion - if true, still show but without animation
    const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    
    if (prefersReducedMotion) {
      // Show brief static version then complete
      setPhase('title');
      setTimeout(handleComplete, 1500);
      return;
    }

    // Small delay before starting
    const startDelay = setTimeout(() => {
      const tl = gsap.timeline();
      timelineRef.current = tl;

      // Ensure letters are visible first
      gsap.set(lettersRef.current, { opacity: 1, y: 0 });

      // Phase 1: Letters fade in one by one
      tl.from(lettersRef.current, {
        opacity: 0,
        y: 80,
        duration: 0.5,
        stagger: 0.12,
        ease: 'power3.out',
      });

      // Phase 2: Hold for a moment
      tl.to({}, { duration: 0.5 });

      // Phase 3: Letters scale up
      tl.to(lettersRef.current, {
        scale: 1.15,
        duration: 0.25,
        ease: 'power2.inOut',
      });

      // Phase 4: Explode outward
      tl.to(lettersRef.current, {
        opacity: 0,
        scale: 2.5,
        x: (i) => (i - 1.5) * 120,
        y: () => (Math.random() - 0.5) * 250,
        rotate: () => (Math.random() - 0.5) * 120,
        duration: 0.6,
        ease: 'power2.in',
        onComplete: () => setPhase('title'),
      });

      // Phase 5: Full title fades in
      tl.fromTo(
        fullTitleRef.current,
        { opacity: 0, y: 50, scale: 0.95 },
        { opacity: 1, y: 0, scale: 1, duration: 0.8, ease: 'power3.out' },
        '-=0.1'
      );

      // Phase 6: Tagline appears
      tl.fromTo(
        taglineRef.current,
        { opacity: 0, y: 25 },
        { opacity: 1, y: 0, duration: 0.5, ease: 'power2.out' },
        '-=0.4'
      );

      // Phase 7: Pause then complete
      tl.to({}, { 
        duration: 1.2,
        onComplete: handleComplete,
      });
    }, 100);

    return () => {
      clearTimeout(startDelay);
      if (timelineRef.current) {
        timelineRef.current.kill();
      }
    };
  }, [handleComplete]);

  const letters = ['H', 'A', 'P', 'L'];

  return (
    <div
      ref={containerRef}
      onClick={handleSkip}
      className={`fixed inset-0 z-[100] flex flex-col items-center justify-center cursor-pointer transition-opacity duration-400 ${
        phase === 'done' ? 'opacity-0 pointer-events-none' : 'opacity-100'
      }`}
      style={{ backgroundColor: 'rgb(20, 15, 50)' }}
    >
      {/* HAPL Letters */}
      <div 
        className={`relative flex items-center justify-center transition-opacity duration-300 ${
          phase === 'title' ? 'opacity-0' : 'opacity-100'
        }`}
      >
        <div className="flex gap-2 md:gap-4">
          {letters.map((letter, i) => (
            <span
              key={i}
              ref={(el) => { lettersRef.current[i] = el; }}
              className="text-[70px] sm:text-[100px] md:text-[140px] font-bold text-white inline-block will-change-transform"
              style={{ 
                textShadow: '0 0 80px rgba(0, 217, 255, 0.6), 0 0 40px rgba(0, 217, 255, 0.3)',
              }}
            >
              {letter}
            </span>
          ))}
        </div>
      </div>

      {/* Full Title */}
      <div
        ref={fullTitleRef}
        className={`absolute inset-0 flex items-center justify-center text-center ${
          phase === 'letters' ? 'opacity-0' : ''
        }`}
        style={{ opacity: phase === 'letters' ? 0 : undefined }}
      >
        <div className="px-6">
          <h1 className="text-3xl sm:text-5xl md:text-7xl font-bold text-white mb-6 leading-tight">
            Holy Abstractive
            <br />
            <span style={{ color: '#00D9FF' }}>Programming Language</span>
          </h1>
        </div>
      </div>

      {/* Tagline */}
      <p
        ref={taglineRef}
        className="absolute bottom-[30%] left-0 right-0 text-center text-lg sm:text-xl md:text-2xl font-light tracking-widest opacity-0 px-4"
        style={{ color: 'rgba(224, 224, 224, 0.9)' }}
      >
        Code with Meaning
      </p>

      {/* Skip hint */}
      <div className="absolute bottom-8 left-0 right-0 text-center">
        <span className="text-sm tracking-wide" style={{ color: 'rgba(224, 224, 224, 0.4)' }}>
          Click anywhere to skip
        </span>
      </div>
    </div>
  );
}
