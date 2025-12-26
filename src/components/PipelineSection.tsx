import { useEffect, useRef, useState } from 'react';
import { gsap } from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';

gsap.registerPlugin(ScrollTrigger);

export default function PipelineSection() {
  const sectionRef = useRef<HTMLElement>(null);
  const headlineRef = useRef<HTMLHeadingElement>(null);
  const pipelineContainerRef = useRef<HTMLDivElement>(null);
  const particleRef = useRef<HTMLDivElement>(null);
  const valueTextRef = useRef<HTMLSpanElement>(null);
  const [activeStage, setActiveStage] = useState(0);

  useEffect(() => {
    const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (prefersReducedMotion) return;

    const ctx = gsap.context(() => {
      // Headline animation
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

      // Pipeline container reveal
      gsap.fromTo(pipelineContainerRef.current,
        { opacity: 0, y: 30 },
        {
          scrollTrigger: {
            trigger: pipelineContainerRef.current,
            start: 'top 70%',
            toggleActions: 'play none none reverse',
          },
          opacity: 1,
          y: 0,
          duration: 0.8,
          ease: 'power2.out',
        }
      );

      // Particle animation through pipeline when in view
      const particleTl = gsap.timeline({
        scrollTrigger: {
          trigger: pipelineContainerRef.current,
          start: 'top 60%',
          toggleActions: 'play none none reverse',
        },
        repeat: -1,
        repeatDelay: 1,
      });

      // Stage 0: Start at value
      particleTl.to(particleRef.current, {
        x: 0,
        duration: 0,
        onStart: () => setActiveStage(0),
      });

      // Stage 1: Move to enhance
      particleTl.to(particleRef.current, {
        x: 180,
        duration: 0.8,
        ease: 'power2.inOut',
        onStart: () => setActiveStage(1),
      });

      // Stage 2: Move to preserve
      particleTl.to(particleRef.current, {
        x: 360,
        duration: 0.8,
        ease: 'power2.inOut',
        onStart: () => setActiveStage(2),
      });

      // Stage 3: Move to execute
      particleTl.to(particleRef.current, {
        x: 540,
        duration: 0.8,
        ease: 'power2.inOut',
        onStart: () => setActiveStage(3),
      });

      // Final state
      particleTl.to(particleRef.current, {
        scale: 1.5,
        boxShadow: '0 0 30px rgba(0, 217, 255, 0.8)',
        duration: 0.4,
        ease: 'power2.out',
      });

      particleTl.to(particleRef.current, {
        opacity: 0,
        scale: 2,
        duration: 0.3,
        ease: 'power2.in',
      });

      particleTl.to(particleRef.current, {
        x: 0,
        scale: 1,
        opacity: 1,
        boxShadow: '0 0 15px rgba(0, 217, 255, 0.5)',
        duration: 0,
        onComplete: () => setActiveStage(0),
      });

    }, sectionRef);

    return () => ctx.revert();
  }, []);

  const stages = [
    { name: 'value', operator: null },
    { name: 'enhance', operator: '|>>' },
    { name: 'preserve', operator: '|->' },
    { name: 'execute', operator: '|=>' },
  ];

  return (
    <section
      ref={sectionRef}
      className="min-h-screen flex flex-col items-center justify-center px-6 py-24 relative overflow-hidden"
    >
      {/* Background */}
      <div className="absolute inset-0 pointer-events-none">
        <div className="absolute top-1/2 left-0 right-0 h-px bg-gradient-to-r from-transparent via-accent/20 to-transparent" />
        <div className="absolute top-1/4 right-10 w-32 h-32 bg-accent/5 rounded-full blur-3xl" />
        <div className="absolute bottom-1/4 left-10 w-48 h-48 bg-primary-light/10 rounded-full blur-3xl" />
      </div>

      <div className="max-w-5xl mx-auto text-center relative z-10">
        {/* Headline */}
        <h2
          ref={headlineRef}
          className="font-bold text-white mb-4 leading-tight"
          style={{ fontSize: 'var(--text-section)' }}
        >
          Data flows you can <span className="text-accent text-glow">see</span>
        </h2>
        <p className="text-text-light/70 text-lg mb-16 max-w-2xl mx-auto">
          Explicit operators make data transformation visible and intuitive.
        </p>

        {/* Pipeline Visualization Card */}
        <div
          ref={pipelineContainerRef}
          className="glass-card rounded-3xl p-10 mx-auto max-w-4xl relative overflow-hidden"
        >
          {/* Animated particle */}
          <div
            ref={particleRef}
            className="absolute top-1/2 left-14 -translate-y-1/2 w-4 h-4 rounded-full z-20"
            style={{
              background: 'radial-gradient(circle, #00D9FF 0%, #00B4D8 100%)',
              boxShadow: '0 0 15px rgba(0, 217, 255, 0.5)',
            }}
          />

          {/* Connection line */}
          <div className="absolute top-1/2 left-16 right-16 h-0.5 -translate-y-1/2 bg-gradient-to-r from-accent/30 via-accent/20 to-accent/30 z-0" />

          {/* Pipeline stages */}
          <div className="flex items-center justify-between relative z-10">
            {stages.map((stage, i) => (
              <div key={i} className="flex items-center">
                {/* Operator */}
                {stage.operator && (
                  <div className={`mr-4 transition-all duration-300 ${activeStage >= i ? 'opacity-100' : 'opacity-40'}`}>
                    <span className="font-mono text-xl font-bold text-accent">
                      {stage.operator}
                    </span>
                  </div>
                )}

                {/* Stage */}
                <div
                  className={`glass-card px-6 py-4 rounded-xl transition-all duration-500 cursor-pointer ${
                    activeStage === i
                      ? 'ring-2 ring-accent shadow-[0_0_30px_rgba(0,217,255,0.3)] scale-105'
                      : 'hover:scale-102'
                  }`}
                >
                  <span
                    ref={i === 0 ? valueTextRef : undefined}
                    className={`font-mono text-lg font-semibold transition-colors duration-300 ${
                      activeStage === i ? 'text-accent' : 'text-text-light'
                    }`}
                  >
                    {stage.name}
                  </span>
                </div>
              </div>
            ))}
          </div>

          {/* Stage description */}
          <div className="mt-8 text-center">
            <p className="text-text-light/60 text-sm">
              {activeStage === 0 && 'Starting value enters the pipeline'}
              {activeStage === 1 && '|>> enhances value with context'}
              {activeStage === 2 && '|-> preserves type through transformation'}
              {activeStage === 3 && '|=> executes with side effects'}
            </p>
          </div>
        </div>

        {/* Code example below */}
        <div className="mt-10 inline-block glass-card rounded-xl px-8 py-5">
          <code className="font-mono text-lg">
            <span className={`transition-colors duration-300 ${activeStage === 0 ? 'text-accent' : 'text-text-light'}`}>value</span>
            <span className={`font-bold transition-colors duration-300 ${activeStage === 1 ? 'text-accent' : 'text-accent/60'}`}> |&gt;&gt; </span>
            <span className={`transition-colors duration-300 ${activeStage === 1 ? 'text-accent' : 'text-text-light/80'}`}>enhance</span>
            <span className={`font-bold transition-colors duration-300 ${activeStage === 2 ? 'text-accent' : 'text-accent/50'}`}> |-&gt; </span>
            <span className={`transition-colors duration-300 ${activeStage === 2 ? 'text-accent' : 'text-text-light/80'}`}>preserve</span>
            <span className={`font-bold transition-colors duration-300 ${activeStage === 3 ? 'text-accent' : 'text-accent/40'}`}> |=&gt; </span>
            <span className={`transition-colors duration-300 ${activeStage === 3 ? 'text-accent' : 'text-text-light/80'}`}>execute</span>
          </code>
        </div>
      </div>
    </section>
  );
}
