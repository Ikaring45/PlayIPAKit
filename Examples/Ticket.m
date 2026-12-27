#import <Foundation/Foundation.h>
int ticketPrice(int zones) { return 120 + 30 * zones; }
NSString *ticketLabel(int zones) {
    return ticketPrice(zones) == 210 ? @"Ticket 210" : @"Other fare";
}
