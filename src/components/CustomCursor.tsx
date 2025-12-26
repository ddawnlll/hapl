import { useEffect, useRef } from 'react';
import { gsap } from 'gsap';

export default function CustomCursor() {
  const cursorOuterRef = useRef<HTMLDivElement>(null);
  const cursorInnerRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (prefersReducedMotion) return;

    // Check if device has touch (mobile devices)
    if ('ontouchstart' in window) return;

    const cursorOuter = cursorOuterRef.current;
    const cursorInner = cursorInnerRef.current;
    if (!cursorOuter || !cursorInner) return;

    let mouseX = 0;
    let mouseY = 0;
    let outerX = 0;
    let outerY = 0;

    const handleMouseMove = (e: MouseEvent) => {
      mouseX = e.clientX;
      mouseY = e.clientY;

      // Inner dot follows exactly
      gsap.set(cursorInner, {
        x: mouseX,
        y: mouseY,
      });
    };

    const handleMouseEnter = () => {
      gsap.to([cursorOuter, cursorInner], {
        opacity: 1,
        duration: 0.3,
      });
    };

    const handleMouseLeave = () => {
      gsap.to([cursorOuter, cursorInner], {
        opacity: 0,
        duration: 0.3,
      });
    };

    // Handle hover on interactive elements
    const handleLinkEnter = () => {
      gsap.to(cursorOuter, {
        scale: 1.5,
        borderColor: 'rgba(0, 217, 255, 0.8)',
        duration: 0.3,
      });
      gsap.to(cursorInner, {
        scale: 0.5,
        backgroundColor: 'rgba(0, 217, 255, 1)',
        duration: 0.3,
      });
    };

    const handleLinkLeave = () => {
      gsap.to(cursorOuter, {
        scale: 1,
        borderColor: 'rgba(0, 217, 255, 0.5)',
        duration: 0.3,
      });
      gsap.to(cursorInner, {
        scale: 1,
        backgroundColor: 'rgba(0, 217, 255, 1)',
        duration: 0.3,
      });
    };

    // Smooth follow for outer circle
    const animate = () => {
      outerX += (mouseX - outerX) * 0.15;
      outerY += (mouseY - outerY) * 0.15;

      gsap.set(cursorOuter, {
        x: outerX,
        y: outerY,
      });

      requestAnimationFrame(animate);
    };

    animate();

    document.addEventListener('mousemove', handleMouseMove);
    document.addEventListener('mouseenter', handleMouseEnter);
    document.addEventListener('mouseleave', handleMouseLeave);

    // Add listeners for interactive elements
    const interactiveElements = document.querySelectorAll('a, button, [role="button"], .cursor-hover');
    interactiveElements.forEach((el) => {
      el.addEventListener('mouseenter', handleLinkEnter);
      el.addEventListener('mouseleave', handleLinkLeave);
    });

    // Hide default cursor
    document.body.style.cursor = 'none';

    return () => {
      document.removeEventListener('mousemove', handleMouseMove);
      document.removeEventListener('mouseenter', handleMouseEnter);
      document.removeEventListener('mouseleave', handleMouseLeave);
      interactiveElements.forEach((el) => {
        el.removeEventListener('mouseenter', handleLinkEnter);
        el.removeEventListener('mouseleave', handleLinkLeave);
      });
      document.body.style.cursor = '';
    };
  }, []);

  // Don't render on touch devices
  if (typeof window !== 'undefined' && 'ontouchstart' in window) {
    return null;
  }

  return (
    <>
      {/* Outer circle - follows with delay */}
      <div
        ref={cursorOuterRef}
        className="fixed top-0 left-0 pointer-events-none z-[9999] opacity-0"
        style={{
          width: '40px',
          height: '40px',
          marginLeft: '-20px',
          marginTop: '-20px',
          border: '2px solid rgba(0, 217, 255, 0.5)',
          borderRadius: '50%',
          transition: 'transform 0.1s ease-out',
        }}
      />
      {/* Inner dot - follows exactly */}
      <div
        ref={cursorInnerRef}
        className="fixed top-0 left-0 pointer-events-none z-[9999] opacity-0"
        style={{
          width: '8px',
          height: '8px',
          marginLeft: '-4px',
          marginTop: '-4px',
          backgroundColor: 'rgba(0, 217, 255, 1)',
          borderRadius: '50%',
          boxShadow: '0 0 10px rgba(0, 217, 255, 0.5)',
        }}
      />
    </>
  );
}
