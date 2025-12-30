import { useEffect, useRef, useState, useCallback } from 'react';
import { gsap } from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';

gsap.registerPlugin(ScrollTrigger);

interface Example {
  prompt: string;
  output: string;
  filename: string;
}

const examples: Example[] = [
  {
    prompt: "Create a function that sorts a list using quicksort",
    filename: "quicksort.hapl",
    output: `###
Quicksort for a List[Int].
- Pure: returns a new sorted list
- Uses structural recursion + exhaustive match
###
abstraction quicksort of lambda xs of [Int] -> [Int]:
    match xs:
        | [] -> []
        | [pivot | rest] ->
            abstraction less_or_eq of [Int] =
                rest |>> filter <| (lambda x of Int -> Bool: x <= pivot)

            abstraction greater of [Int] =
                rest |>> filter <| (lambda x of Int -> Bool: x > pivot)

            (quicksort(less_or_eq))
              |> concat <| [pivot]
              |> concat <| (quicksort(greater))`
  },
  {
    prompt: "Given a list of integers, return the sum of squares of the even elements.",
    filename: "sum_even_squares.hapl",
    output: `###
sum_even_squares(xs):
- Keep only even numbers
- Square each remaining number
- Fold (reduce) by addition starting from 0
###
abstraction sum_even_squares of lambda xs of [Int] -> Int:
    xs
      |>> filter <| (lambda x of Int -> Bool: (x % 2) == 0)
      |>> map    <| (lambda x of Int -> Int: x * x)
      |>> fold   <| add <| 0`
  },
  {
    prompt: "Create a safe division function that returns the integer quotient, rejecting division by zero and ensuring the result is consistent with integer division",
    filename: "safe_div.hapl",
    output: `bind abstraction safe_div of
    requires lambda input: input.den != 0
    ensures  lambda output: output * input.den <= input.num
    lambda input of abstraction DivInput of type which
        | num: Int
        | den: Int
    -> Int:
        input.num / input.den`
  }
];

export default function AISection() {
  const sectionRef = useRef<HTMLElement>(null);
  const headlineRef = useRef<HTMLDivElement>(null);
  const cardRef = useRef<HTMLDivElement>(null);
  const contentRef = useRef<HTMLDivElement>(null);
  
  const [displayText, setDisplayText] = useState('');
  const [isTyping, setIsTyping] = useState(false);
  const [showingPrompt, setShowingPrompt] = useState(true);
  const [currentExampleIndex, setCurrentExampleIndex] = useState(0);
  const [hasStarted, setHasStarted] = useState(false);
  const [isFading, setIsFading] = useState(false);

  const currentExample = examples[currentExampleIndex];

  const typeText = useCallback((
    text: string, 
    delay: number,
    onComplete?: () => void
  ) => {
    let index = 0;
    setDisplayText('');
    setIsTyping(true);
    
    const interval = setInterval(() => {
      if (index < text.length) {
        setDisplayText(text.substring(0, index + 1));
        index++;
      } else {
        clearInterval(interval);
        setIsTyping(false);
        onComplete?.();
      }
    }, delay);
    
    return () => clearInterval(interval);
  }, []);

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
            onEnter: () => {
              if (!hasStarted) {
                setHasStarted(true);
              }
            }
          },
          opacity: 1,
          y: 0,
          duration: 1,
          ease: 'power3.out',
        }
      );

      // Card animation
      gsap.fromTo(cardRef.current,
        { opacity: 0, y: 30, scale: 0.98 },
        {
          scrollTrigger: {
            trigger: sectionRef.current,
            start: 'top 60%',
            toggleActions: 'play none none reverse',
          },
          opacity: 1,
          y: 0,
          scale: 1,
          duration: 0.8,
          delay: 0.3,
          ease: 'power3.out',
        }
      );
    }, sectionRef);

    return () => ctx.revert();
  }, [hasStarted]);

  // Animation cycle
  useEffect(() => {
    if (!hasStarted) return;

    let cleanup: (() => void) | undefined;

    const runCycle = () => {
      // Start with prompt
      setShowingPrompt(true);
      setIsFading(false);
      
      cleanup = typeText(currentExample.prompt, 25, () => {
        // After prompt typed, wait then fade
        setTimeout(() => {
          setIsFading(true);
          
          // After fade out, switch to output
          setTimeout(() => {
            setShowingPrompt(false);
            setIsFading(false);
            setDisplayText('');
            
            // Type the output
            cleanup = typeText(currentExample.output, 8, () => {
              // After output typed, wait then fade and move to next
              setTimeout(() => {
                setIsFading(true);
                
                setTimeout(() => {
                  setCurrentExampleIndex((prev) => (prev + 1) % examples.length);
                }, 500);
              }, 2500);
            });
          }, 500);
        }, 1200);
      });
    };

    const startTimeout = setTimeout(runCycle, 600);

    return () => {
      clearTimeout(startTimeout);
      if (cleanup) cleanup();
    };
  }, [hasStarted, currentExampleIndex, typeText, currentExample]);

  return (
    <section
      ref={sectionRef}
      className="flex items-center justify-center px-4 sm:px-6 py-16 sm:py-24 relative overflow-hidden"
      style={{ minHeight: '100vh' }}
    >
      {/* Background elements */}
      <div className="absolute inset-0 pointer-events-none">
        <div className="absolute top-1/3 left-1/4 w-96 h-96 bg-accent/5 rounded-full blur-3xl" />
        <div className="absolute bottom-1/3 right-1/4 w-72 h-72 bg-primary-light/30 rounded-full blur-3xl" />
        {/* Animated particles */}
        <div className="absolute top-1/2 left-1/2 -translate-x-1/2 -translate-y-1/2">
          <div className="w-2 h-2 bg-accent/40 rounded-full absolute animate-pulse" style={{ top: '-100px', left: '150px' }} />
          <div className="w-1.5 h-1.5 bg-accent/30 rounded-full absolute animate-pulse" style={{ top: '80px', left: '-200px', animationDelay: '0.5s' }} />
          <div className="w-2.5 h-2.5 bg-accent/50 rounded-full absolute animate-pulse" style={{ top: '120px', left: '250px', animationDelay: '1s' }} />
        </div>
      </div>

      <div className="max-w-4xl mx-auto relative z-10 w-full">
        {/* Headline */}
        <div ref={headlineRef} className="text-center mb-8 sm:mb-12">
          <h2
            className="font-bold text-white mb-3 sm:mb-4 leading-tight text-2xl sm:text-3xl md:text-4xl lg:text-5xl"
          >
            Write less, <span className="text-accent text-glow">think more</span>
          </h2>
          <p className="text-text-light/70 text-base sm:text-lg max-w-2xl mx-auto px-2">
            Hapl comes with its own fine-tuned LLMs. Describe what you need, 
            and let AI generate elegant, type-safe code in seconds.
          </p>
        </div>

        {/* Single Card with Cycling Content */}
        <div ref={cardRef} className="relative">
          <div className="glass-card rounded-2xl overflow-hidden transition-all duration-500 hover:shadow-[0_0_50px_rgba(0,217,255,0.2)]">
            {/* Header */}
            <div className="flex items-center justify-between px-4 sm:px-6 py-3 sm:py-4 border-b border-white/10">
              <div className="flex items-center gap-2 sm:gap-3">
                <div className="flex gap-1.5 sm:gap-2">
                  <div className="w-2.5 h-2.5 sm:w-3 sm:h-3 rounded-full bg-red-500/80" />
                  <div className="w-2.5 h-2.5 sm:w-3 sm:h-3 rounded-full bg-yellow-500/80" />
                  <div className="w-2.5 h-2.5 sm:w-3 sm:h-3 rounded-full bg-green-500/80" />
                </div>
                <span className="text-text-light/40 text-xs sm:text-sm font-mono ml-1 sm:ml-2 hidden sm:inline">
                  {showingPrompt ? 'prompt' : currentExample.filename}
                </span>
              </div>
              <div className="flex items-center gap-2">
                {showingPrompt ? (
                  <div className="flex items-center gap-2">
                    <div className="w-6 h-6 rounded-full bg-gradient-to-br from-accent to-accent/60 flex items-center justify-center">
                      <svg className="w-3 h-3 text-primary-dark" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M8 10h.01M12 10h.01M16 10h.01M9 16H5a2 2 0 01-2-2V6a2 2 0 012-2h14a2 2 0 012 2v8a2 2 0 01-2 2h-5l-5 5v-5z" />
                      </svg>
                    </div>
                    <span className="text-xs font-medium text-accent uppercase tracking-wider">Prompt</span>
                  </div>
                ) : (
                  <div className="flex items-center gap-2">
                    <div className="w-6 h-6 rounded-full bg-gradient-to-br from-green-400 to-green-600 flex items-center justify-center">
                      <svg className="w-3 h-3 text-primary-dark" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M9.663 17h4.673M12 3v1m6.364 1.636l-.707.707M21 12h-1M4 12H3m3.343-5.657l-.707-.707m2.828 9.9a5 5 0 117.072 0l-.548.547A3.374 3.374 0 0014 18.469V19a2 2 0 11-4 0v-.531c0-.895-.356-1.754-.988-2.386l-.548-.547z" />
                      </svg>
                    </div>
                    <span className="text-xs font-medium text-green-400 uppercase tracking-wider">Generated</span>
                    {isTyping && (
                      <span className="text-xs text-accent animate-pulse ml-1">● Generating...</span>
                    )}
                  </div>
                )}
              </div>
            </div>
            
            {/* Content */}
            <div 
              ref={contentRef}
              className={`p-4 sm:p-6 transition-opacity duration-500 ${isFading ? 'opacity-0' : 'opacity-100'}`}
              style={{ minHeight: '250px' }}
            >
              {showingPrompt ? (
                <p className="text-text-light text-base sm:text-lg md:text-xl leading-relaxed">
                  {displayText}
                  {isTyping && (
                    <span className="inline-block w-0.5 h-5 sm:h-6 bg-accent ml-1 animate-pulse" />
                  )}
                </p>
              ) : (
                <pre className="text-xs sm:text-sm font-mono text-text-light leading-relaxed whitespace-pre-wrap overflow-x-auto">
                  {displayText}
                  {isTyping && (
                    <span className="inline-block w-0.5 h-3 sm:h-4 bg-accent ml-0.5 animate-pulse" />
                  )}
                </pre>
              )}
            </div>

            {/* Progress indicator */}
            <div className="px-6 pb-4 flex justify-center gap-2">
              {examples.map((_, index) => (
                <div

                  key={index}
                  className={`w-2 h-2 rounded-full transition-all duration-300 ${
                    index === currentExampleIndex 
                      ? 'bg-accent w-6' 
                      : 'bg-white/20 hover:bg-white/40'
                  }`}
                />
              ))}
            </div>
          </div>
        </div>

        {/* Features */}
        <div className="mt-8 sm:mt-12 grid grid-cols-1 sm:grid-cols-2 md:grid-cols-3 gap-4 sm:gap-6">
          <div className="glass-card glass-card-hover rounded-xl p-4 sm:p-6 text-center">
            <div className="w-12 h-12 mx-auto mb-4 rounded-full bg-accent/10 flex items-center justify-center">
              <svg className="w-6 h-6 text-accent" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M13 10V3L4 14h7v7l9-11h-7z" />
              </svg>
            </div>
            <h3 className="text-white font-semibold mb-2">Instant Generation</h3>
            <p className="text-text-light/60 text-sm">Code generated in milliseconds, optimized for performance.</p>
          </div>
          
          <div className="glass-card glass-card-hover rounded-xl p-6 text-center">
            <div className="w-12 h-12 mx-auto mb-4 rounded-full bg-accent/10 flex items-center justify-center">
              <svg className="w-6 h-6 text-accent" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M9 12l2 2 4-4m5.618-4.016A11.955 11.955 0 0112 2.944a11.955 11.955 0 01-8.618 3.04A12.02 12.02 0 003 9c0 5.591 3.824 10.29 9 11.622 5.176-1.332 9-6.03 9-11.622 0-1.042-.133-2.052-.382-3.016z" />
              </svg>
            </div>
            <h3 className="text-white font-semibold mb-2">Type-Safe Output</h3>
            <p className="text-text-light/60 text-sm">Every generated function includes contracts and type safety.</p>
          </div>
          
          <div className="glass-card glass-card-hover rounded-xl p-6 text-center">
            <div className="w-12 h-12 mx-auto mb-4 rounded-full bg-accent/10 flex items-center justify-center">
              <svg className="w-6 h-6 text-accent" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M4.318 6.318a4.5 4.5 0 000 6.364L12 20.364l7.682-7.682a4.5 4.5 0 00-6.364-6.364L12 7.636l-1.318-1.318a4.5 4.5 0 00-6.364 0z" />
              </svg>
            </div>
            <h3 className="text-white font-semibold mb-2">Fine-tuned for Hapl</h3>
            <p className="text-text-light/60 text-sm">Custom LLMs trained specifically on Hapl's paradigms and syntax.</p>
          </div>
        </div>
      </div>
    </section>
  );
}
