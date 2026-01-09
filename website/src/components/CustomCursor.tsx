import { useEffect, useRef } from 'react';

export default function CustomCursor() {
  const cursorRef = useRef<HTMLDivElement>(null);
  const dotRef = useRef<HTMLDivElement>(null);
  const mousePos = useRef({ x: -100, y: -100 });
  const cursorPos = useRef({ x: -100, y: -100 });
  const isHovering = useRef(false);
  const rafRef = useRef<number>(0);

  useEffect(() => {
    // Check for touch devices
    if ('ontouchstart' in window) return;
    
    // Check for reduced motion
    const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (prefersReducedMotion) return;

    const cursor = cursorRef.current;
    const dot = dotRef.current;
    if (!cursor || !dot) return;

    // Smooth animation loop
    const animate = () => {
      // Very smooth easing
      const ease = 0.12;
      cursorPos.current.x += (mousePos.current.x - cursorPos.current.x) * ease;
      cursorPos.current.y += (mousePos.current.y - cursorPos.current.y) * ease;

      // Apply transform to outer ring (follows with delay)
      cursor.style.transform = `translate3d(${cursorPos.current.x}px, ${cursorPos.current.y}px, 0)`;
      
      // Dot follows exactly
      dot.style.transform = `translate3d(${mousePos.current.x}px, ${mousePos.current.y}px, 0)`;

      rafRef.current = requestAnimationFrame(animate);
    };

    // Mouse move handler
    const onMouseMove = (e: MouseEvent) => {
      mousePos.current.x = e.clientX;
      mousePos.current.y = e.clientY;
      
      cursor.style.opacity = '1';
      dot.style.opacity = '1';
    };

    // Mouse leave document
    const onMouseLeave = () => {
      cursor.style.opacity = '0';
      dot.style.opacity = '0';
    };

    // Hover handlers for clickable elements
    const onLinkEnter = () => {
      isHovering.current = true;
      cursor.classList.add('cursor-hovering');
      dot.classList.add('dot-hovering');
    };

    const onLinkLeave = () => {
      isHovering.current = false;
      cursor.classList.remove('cursor-hovering');
      dot.classList.remove('dot-hovering');
    };

    // Attach hover listeners to all interactive elements
    const attachListeners = () => {
      const interactives = document.querySelectorAll('a, button, [role="button"], input, select, textarea, .cursor-hover, [onclick]');
      interactives.forEach(el => {
        el.addEventListener('mouseenter', onLinkEnter);
        el.addEventListener('mouseleave', onLinkLeave);
      });
      return interactives;
    };

    // Initial attachment
    let elements = attachListeners();

    // Re-attach on DOM changes (for dynamically added elements)
    const observer = new MutationObserver(() => {
      // Remove old listeners
      elements.forEach(el => {
        el.removeEventListener('mouseenter', onLinkEnter);
        el.removeEventListener('mouseleave', onLinkLeave);
      });
      // Attach new listeners
      elements = attachListeners();
    });

    observer.observe(document.body, {
      childList: true,
      subtree: true,
    });

    // Start animation
    rafRef.current = requestAnimationFrame(animate);

    // Add global listeners
    document.addEventListener('mousemove', onMouseMove, { passive: true });
    document.documentElement.addEventListener('mouseleave', onMouseLeave);

    return () => {
      cancelAnimationFrame(rafRef.current);
      document.removeEventListener('mousemove', onMouseMove);
      document.documentElement.removeEventListener('mouseleave', onMouseLeave);
      observer.disconnect();
      elements.forEach(el => {
        el.removeEventListener('mouseenter', onLinkEnter);
        el.removeEventListener('mouseleave', onLinkLeave);
      });
    };
  }, []);

  // Don't render on touch devices
  if (typeof window !== 'undefined' && 'ontouchstart' in window) {
    return null;
  }

  return (
    <>
      <style>{`
        .custom-cursor {
          position: fixed;
          top: 0;
          left: 0;
          width: 32px;
          height: 32px;
          margin-left: -16px;
          margin-top: -16px;
          border-radius: 50%;
          pointer-events: none;
          z-index: 99999;
          opacity: 0;
          background: transparent;
          border: 1.5px solid rgba(0, 217, 255, 0.5);
          transition: 
            width 0.25s cubic-bezier(0.16, 1, 0.3, 1),
            height 0.25s cubic-bezier(0.16, 1, 0.3, 1),
            margin 0.25s cubic-bezier(0.16, 1, 0.3, 1),
            border-color 0.2s ease,
            border-width 0.2s ease,
            opacity 0.2s ease;
          will-change: transform;
        }
        
        .custom-cursor.cursor-hovering {
          width: 48px;
          height: 48px;
          margin-left: -24px;
          margin-top: -24px;
          border-color: rgba(0, 217, 255, 0.9);
          border-width: 2px;
        }
        
        .custom-dot {
          position: fixed;
          top: 0;
          left: 0;
          width: 6px;
          height: 6px;
          margin-left: -3px;
          margin-top: -3px;
          border-radius: 50%;
          pointer-events: none;
          z-index: 99999;
          opacity: 0;
          background-color: rgba(0, 217, 255, 1);
          box-shadow: 0 0 10px rgba(0, 217, 255, 0.7);
          transition: 
            width 0.2s cubic-bezier(0.16, 1, 0.3, 1),
            height 0.2s cubic-bezier(0.16, 1, 0.3, 1),
            margin 0.2s cubic-bezier(0.16, 1, 0.3, 1),
            box-shadow 0.2s ease,
            opacity 0.2s ease;
          will-change: transform;
        }
        
        .custom-dot.dot-hovering {
          width: 4px;
          height: 4px;
          margin-left: -2px;
          margin-top: -2px;
          box-shadow: 0 0 16px rgba(0, 217, 255, 1);
        }
      `}</style>
      
      <div ref={cursorRef} className="custom-cursor" />
      <div ref={dotRef} className="custom-dot" />
    </>
  );
}
