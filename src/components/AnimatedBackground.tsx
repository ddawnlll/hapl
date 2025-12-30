import { useEffect, useRef } from 'react';

interface Square {
  x: number;
  y: number;
  size: number;
  rotation: number;
  rotationSpeed: number;
  opacity: number;
  baseOpacity: number;
  scale: number;
  layer: 'background' | 'midground' | 'foreground';
  speedMultiplier: number;
  driftSpeedX: number;
  driftSpeedY: number;
  pulsePhase: number;
  pulseSpeed: number;
  hue: number;
  shimmerOffset: number;
}

const LAYER_CONFIG = {
  background: { speed: 0.3, opacity: 0.06, sizeRange: [80, 140] },
  midground: { speed: 0.6, opacity: 0.1, sizeRange: [50, 100] },
  foreground: { speed: 1.0, opacity: 0.14, sizeRange: [30, 70] },
};

function initSquares(width: number, height: number): Square[] {
  const squares: Square[] = [];
  const layers: Array<'background' | 'midground' | 'foreground'> = ['background', 'midground', 'foreground'];
  const squaresPerLayer = { background: 8, midground: 6, foreground: 5 };

  layers.forEach(layer => {
    const config = LAYER_CONFIG[layer];
    for (let i = 0; i < squaresPerLayer[layer]; i++) {
      const size = config.sizeRange[0] + Math.random() * (config.sizeRange[1] - config.sizeRange[0]);
      squares.push({
        x: Math.random() * (width + 200) - 100,
        y: Math.random() * (height + 200) - 100,
        size,
        rotation: Math.random() * Math.PI * 2,
        rotationSpeed: (Math.random() - 0.5) * 0.001 * config.speed,
        opacity: config.opacity * (0.6 + Math.random() * 0.4),
        baseOpacity: config.opacity * (0.6 + Math.random() * 0.4),
        scale: 1,
        layer,
        speedMultiplier: config.speed,
        driftSpeedX: (Math.random() - 0.5) * 0.2 * config.speed,
        driftSpeedY: (Math.random() - 0.5) * 0.15 * config.speed,
        pulsePhase: Math.random() * Math.PI * 2,
        pulseSpeed: 0.0004 + Math.random() * 0.0002,
        hue: 195 + Math.random() * 25,
        shimmerOffset: Math.random() * Math.PI * 2,
      });
    }
  });

  return squares;
}

function drawSquare(
  ctx: CanvasRenderingContext2D,
  square: Square,
  time: number,
  shimmerAngle: number
) {
  const { x, y, size, rotation, opacity, scale, hue, shimmerOffset } = square;
  
  ctx.save();
  ctx.translate(x, y);
  ctx.rotate(rotation);
  ctx.scale(scale, scale);

  const halfSize = size / 2;

  // Create gradient for glossy effect
  const gradient = ctx.createLinearGradient(-halfSize, -halfSize, halfSize, halfSize);
  gradient.addColorStop(0, `hsla(${hue}, 80%, 75%, ${opacity * 1.3})`);
  gradient.addColorStop(0.4, `hsla(${hue}, 70%, 60%, ${opacity})`);
  gradient.addColorStop(1, `hsla(${hue}, 60%, 45%, ${opacity * 0.6})`);

  // Draw main square with rounded corners
  ctx.fillStyle = gradient;
  ctx.beginPath();
  ctx.roundRect(-halfSize, -halfSize, size, size, size * 0.12);
  ctx.fill();

  // Inner glow
  const innerGradient = ctx.createRadialGradient(0, 0, 0, 0, 0, halfSize);
  innerGradient.addColorStop(0, `hsla(${hue}, 90%, 85%, ${opacity * 0.3})`);
  innerGradient.addColorStop(0.6, `hsla(${hue}, 80%, 70%, ${opacity * 0.1})`);
  innerGradient.addColorStop(1, 'transparent');
  
  ctx.fillStyle = innerGradient;
  ctx.beginPath();
  ctx.roundRect(-halfSize * 0.75, -halfSize * 0.75, size * 0.75, size * 0.75, size * 0.1);
  ctx.fill();

  // Specular highlight
  const shimmerPhase = (shimmerAngle + shimmerOffset) % (Math.PI * 2);
  const shimmerIntensity = Math.max(0, Math.sin(shimmerPhase)) * 0.35;
  
  if (shimmerIntensity > 0.08) {
    const specularGradient = ctx.createLinearGradient(-halfSize, -halfSize, 0, 0);
    specularGradient.addColorStop(0, `hsla(0, 0%, 100%, ${shimmerIntensity * opacity * 1.8})`);
    specularGradient.addColorStop(0.4, `hsla(${hue}, 50%, 90%, ${shimmerIntensity * opacity * 0.6})`);
    specularGradient.addColorStop(1, 'transparent');

    ctx.fillStyle = specularGradient;
    ctx.beginPath();
    ctx.roundRect(-halfSize * 0.85, -halfSize * 0.85, size * 0.45, size * 0.25, size * 0.06);
    ctx.fill();
  }

  // Edge glow
  ctx.strokeStyle = `hsla(${hue}, 75%, 70%, ${opacity * 0.5})`;
  ctx.lineWidth = 1;
  ctx.beginPath();
  ctx.roundRect(-halfSize, -halfSize, size, size, size * 0.12);
  ctx.stroke();

  // Corner light flare
  const flareIntensity = (Math.sin(time * 0.0008 + shimmerOffset) + 1) * 0.5;
  if (flareIntensity > 0.4) {
    const flareGradient = ctx.createRadialGradient(
      -halfSize + size * 0.12, -halfSize + size * 0.12, 0,
      -halfSize + size * 0.12, -halfSize + size * 0.12, size * 0.2
    );
    flareGradient.addColorStop(0, `hsla(0, 0%, 100%, ${flareIntensity * opacity * 0.6})`);
    flareGradient.addColorStop(0.6, `hsla(${hue}, 60%, 85%, ${flareIntensity * opacity * 0.2})`);
    flareGradient.addColorStop(1, 'transparent');
    
    ctx.fillStyle = flareGradient;
    ctx.beginPath();
    ctx.arc(-halfSize + size * 0.12, -halfSize + size * 0.12, size * 0.2, 0, Math.PI * 2);
    ctx.fill();
  }

  ctx.restore();
}

export default function AnimatedBackground() {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const animationRef = useRef<number>(0);
  const squaresRef = useRef<Square[]>([]);
  const timeRef = useRef<number>(0);
  const shimmerAngleRef = useRef<number>(0);
  const isInitializedRef = useRef<boolean>(false);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;

    // Prevent multiple initializations
    if (isInitializedRef.current) return;
    isInitializedRef.current = true;

    const ctx = canvas.getContext('2d');
    if (!ctx) return;

    // Check for reduced motion preference or mobile/touch devices
    const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    const isMobile = window.innerWidth < 768 || 'ontouchstart' in window;

    const resizeCanvas = () => {
      const dpr = Math.min(window.devicePixelRatio || 1, 2); // Cap DPR for performance
      const rect = canvas.getBoundingClientRect();
      canvas.width = rect.width * dpr;
      canvas.height = rect.height * dpr;
      ctx.scale(dpr, dpr);
      squaresRef.current = initSquares(rect.width, rect.height);
    };

    resizeCanvas();
    
    // Debounced resize handler
    let resizeTimeout: number;
    const handleResize = () => {
      clearTimeout(resizeTimeout);
      resizeTimeout = window.setTimeout(resizeCanvas, 200);
    };
    window.addEventListener('resize', handleResize);

    if (prefersReducedMotion || isMobile) {
      // Draw static frame for reduced motion or mobile
      const width = canvas.width / (window.devicePixelRatio || 1);
      const height = canvas.height / (window.devicePixelRatio || 1);
      ctx.clearRect(0, 0, width, height);
      // Draw fewer squares on mobile for performance
      const squaresToDraw = isMobile ? squaresRef.current.slice(0, 8) : squaresRef.current;
      squaresToDraw.forEach(square => {
        drawSquare(ctx, square, 0, 0);
      });
      return () => {
        window.removeEventListener('resize', handleResize);
      };
    }

    // Animation loop
    const animate = () => {
      const width = canvas.width / (Math.min(window.devicePixelRatio || 1, 2));
      const height = canvas.height / (Math.min(window.devicePixelRatio || 1, 2));
      const time = timeRef.current;

      ctx.clearRect(0, 0, width, height);

      // Update shimmer angle
      shimmerAngleRef.current += 0.012;
      if (shimmerAngleRef.current > Math.PI * 2) {
        shimmerAngleRef.current = 0;
      }

      // Sort by layer for depth
      const sortedSquares = [...squaresRef.current].sort((a, b) => {
        const order = { background: 0, midground: 1, foreground: 2 };
        return order[a.layer] - order[b.layer];
      });

      // Update and draw
      sortedSquares.forEach(square => {
        // Pulse animation (elastic scale)
        square.pulsePhase += square.pulseSpeed * 16;
        const pulseValue = Math.sin(square.pulsePhase);
        square.scale = 1 + pulseValue * 0.08;
        square.opacity = square.baseOpacity * (0.88 + pulseValue * 0.12);

        // Drift movement
        const driftX = Math.sin(time * 0.0002 + square.shimmerOffset) * 0.5;
        const driftY = Math.cos(time * 0.00015 + square.shimmerOffset) * 0.4;
        
        square.x += square.driftSpeedX + driftX * square.speedMultiplier * 0.1;
        square.y += square.driftSpeedY + driftY * square.speedMultiplier * 0.1;

        // Wrap around
        if (square.x > width + square.size) square.x = -square.size;
        if (square.x < -square.size) square.x = width + square.size;
        if (square.y > height + square.size) square.y = -square.size;
        if (square.y < -square.size) square.y = height + square.size;

        // Rotation
        square.rotation += square.rotationSpeed;

        drawSquare(ctx, square, time, shimmerAngleRef.current);
      });

      timeRef.current += 16;
      animationRef.current = requestAnimationFrame(animate);
    };

    animationRef.current = requestAnimationFrame(animate);

    return () => {
      window.removeEventListener('resize', handleResize);
      clearTimeout(resizeTimeout);
      if (animationRef.current) {
        cancelAnimationFrame(animationRef.current);
      }
      isInitializedRef.current = false;
    };
  }, []);

  return (
    <canvas
      ref={canvasRef}
      className="absolute inset-0 w-full h-full pointer-events-none"
      style={{ 
        opacity: 0.8,
        mixBlendMode: 'screen',
      }}
      aria-hidden="true"
    />
  );
}
