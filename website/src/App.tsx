import { useEffect, useState } from 'react';
import { gsap } from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';

import CustomCursor from './components/CustomCursor';
import Navigation from './components/Navigation';
import LandingAnimation from './components/LandingAnimation';
import HeroSection from './components/HeroSection';
import WhatIsSection from './components/WhatIsSection';
import EnsureSection from './components/EnsureSection';
import PipelineSection from './components/PipelineSection';
import ParadigmsSection from './components/ParadigmsSection';
import AISection from './components/AISection';
import CTASection from './components/CTASection';
import ScrollProgress from './components/ScrollProgress';

gsap.registerPlugin(ScrollTrigger);

function App() {
  const [showLanding, setShowLanding] = useState(true);

  // Control scroll during landing animation
  useEffect(() => {
    if (showLanding) {
      document.body.style.overflowY = 'hidden';
    } else {
      document.body.style.overflowY = 'auto';
      setTimeout(() => {
        ScrollTrigger.refresh();
      }, 100);
    }

    return () => {
      document.body.style.overflowY = 'auto';
    };
  }, [showLanding]);

  const handleLandingComplete = () => {
    setShowLanding(false);
  };

  return (
    <>
      {/* Custom Cursor */}
      <CustomCursor />

      {/* Landing Animation */}
      {showLanding && (
        <LandingAnimation onComplete={handleLandingComplete} />
      )}

      {/* Scroll Progress */}
      <ScrollProgress />

      {/* Navigation */}
      <Navigation />

      {/* Main Content */}
      <main className="min-h-screen" style={{ backgroundColor: 'rgb(32, 24, 77)' }}>
        <HeroSection />
        <WhatIsSection />
        <EnsureSection />
        <PipelineSection />
        <ParadigmsSection />
        <AISection />
        <CTASection />
      </main>
    </>
  );
}

export default App;
